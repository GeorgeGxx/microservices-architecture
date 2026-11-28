import { CanActivate, ExecutionContext, Injectable, UnauthorizedException } from '@nestjs/common';
import { createPublicKey, createVerify, JsonWebKey as CryptoJsonWebKey, KeyObject } from 'node:crypto';
import type { Request } from 'express';

interface JwkEntry {
  kty: string;
  kid?: string;
  n?: string;
  e?: string;
}

@Injectable()
export class KeycloakAuthGuard implements CanActivate {
  private cachedKeys = new Map<string, KeyObject>();
  private fetchedAt = 0;

  async canActivate(context: ExecutionContext): Promise<boolean> {
    if ((process.env.SECURITY_ENABLED || '').toLowerCase() === 'false') {
      return true;
    }

    const req = context.switchToHttp().getRequest<Request>();
    const authHeader = req.headers.authorization || '';
    if (!authHeader.startsWith('Bearer ')) {
      throw new UnauthorizedException('Missing or invalid Authorization header');
    }

    const token = authHeader.slice(7).trim();
    const parts = token.split('.');
    if (parts.length !== 3) {
      throw new UnauthorizedException('Malformed JWT');
    }

    const header = JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8')) as {
      alg?: string;
      kid?: string;
    };
    if (header.alg !== 'RS256' || !header.kid) {
      throw new UnauthorizedException('Unsupported JWT algorithm or missing kid');
    }

    const key = await this.getSigningKey(header.kid);
    const verifier = createVerify('RSA-SHA256');
    verifier.update(`${parts[0]}.${parts[1]}`);
    verifier.end();

    const sig = Buffer.from(parts[2], 'base64url');
    if (!verifier.verify(key, sig)) {
      throw new UnauthorizedException('Invalid JWT signature');
    }

    const claims = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8')) as {
      exp?: number;
      nbf?: number;
      iss?: string;
      sub?: string;
    };

    const now = Math.floor(Date.now() / 1000);
    if (typeof claims.exp !== 'number' || now >= claims.exp) {
      throw new UnauthorizedException('Expired JWT');
    }
    if (typeof claims.nbf === 'number' && now < claims.nbf) {
      throw new UnauthorizedException('JWT not yet valid');
    }

    const expectedIssuer = (process.env.KEYCLOAK_ISSUER_URI || '').replace(/\/+$/, '');
    const tokenIssuer = (claims.iss || '').replace(/\/+$/, '');
    if (expectedIssuer ? tokenIssuer !== expectedIssuer : !tokenIssuer.endsWith('/realms/microservices-realm')) {
      throw new UnauthorizedException('Invalid JWT issuer');
    }

    return true;
  }

  private async getSigningKey(kid: string): Promise<KeyObject> {
    const now = Date.now();
    if (now - this.fetchedAt < 5 * 60 * 1000 && this.cachedKeys.has(kid)) {
      return this.cachedKeys.get(kid)!;
    }

    const jwksUri =
      process.env.KEYCLOAK_JWT_URI ||
      'http://keycloak:8181/realms/microservices-realm/protocol/openid-connect/certs';
    const resp = await fetch(jwksUri, { signal: AbortSignal.timeout(5000) });
    if (!resp.ok) {
      throw new UnauthorizedException('Unable to reach JWKS endpoint');
    }
    const body = (await resp.json()) as { keys?: JwkEntry[] };
    const next = new Map<string, KeyObject>();
    for (const jwk of body.keys || []) {
      if (jwk.kty === 'RSA' && jwk.kid && jwk.n && jwk.e) {
        next.set(jwk.kid, createPublicKey({ key: jwk as unknown as CryptoJsonWebKey, format: 'jwk' }));
      }
    }
    this.cachedKeys = next;
    this.fetchedAt = now;

    const key = this.cachedKeys.get(kid);
    if (!key) {
      throw new UnauthorizedException('Matching signing key not found');
    }
    return key;
  }
}
