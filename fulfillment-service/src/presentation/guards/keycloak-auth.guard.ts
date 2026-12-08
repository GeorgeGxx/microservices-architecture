import { CanActivate, ExecutionContext, Injectable, Logger, UnauthorizedException } from '@nestjs/common';
import { createPublicKey, createVerify, JsonWebKey as CryptoJsonWebKey, KeyObject } from 'node:crypto';
import type { Request } from 'express';

interface JwkEntry {
  kty: string;
  kid?: string;
  n?: string;
  e?: string;
}

function trimTrailingSlashes(value: string): string {
  let end = value.length;
  while (end > 0 && value[end - 1] === '/') {
    end -= 1;
  }
  return value.slice(0, end);
}

function configuredJwksUri(): string {
  const value = process.env.KEYCLOAK_JWT_URI;
  if (!value) {
    throw new UnauthorizedException('Keycloak JWKS endpoint is not configured');
  }

  let uri: URL;
  try {
    uri = new URL(value);
  } catch {
    throw new UnauthorizedException('Keycloak JWKS endpoint is invalid');
  }

  const isLocalEndpoint =
    uri.hostname === 'localhost' ||
    uri.hostname === '127.0.0.1' ||
    uri.hostname === 'keycloak' ||
    uri.hostname.endsWith('.svc.cluster.local');
  if (uri.protocol !== 'https:' && !(uri.protocol === 'http:' && isLocalEndpoint)) {
    throw new UnauthorizedException('Keycloak JWKS endpoint must use HTTPS outside local infrastructure');
  }
  return uri.toString();
}

@Injectable()
export class KeycloakAuthGuard implements CanActivate {
  private readonly logger = new Logger(KeycloakAuthGuard.name);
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

    const expectedIssuer = trimTrailingSlashes(process.env.KEYCLOAK_ISSUER_URI || '');
    const tokenIssuer = trimTrailingSlashes(claims.iss || '');
    if (expectedIssuer ? tokenIssuer !== expectedIssuer : !tokenIssuer.endsWith('/realms/microservices-realm')) {
      throw new UnauthorizedException('Invalid JWT issuer');
    }

    return true;
  }

  private async getSigningKey(kid: string): Promise<KeyObject> {
    const now = Date.now();
    const cached = this.cachedKeys.get(kid);
    if (now - this.fetchedAt < 5 * 60 * 1000 && cached) {
      return cached;
    }

    try {
      await this.refreshJwksKeys(now);
    } catch (err) {
      if (cached && now - this.fetchedAt < 24 * 60 * 60 * 1000) {
        this.logger.warn(`JWKS refresh failed (${this.formatError(err)}); using cached key for kid=${kid}`);
        return cached;
      }
      if (err instanceof UnauthorizedException) {
        throw err;
      }
      throw new UnauthorizedException('Unable to reach JWKS endpoint');
    }

    const key = this.cachedKeys.get(kid);
    if (!key) {
      throw new UnauthorizedException('Matching signing key not found');
    }
    return key;
  }

  private async refreshJwksKeys(now: number): Promise<void> {
    const resp = await fetch(configuredJwksUri(), { signal: AbortSignal.timeout(5000) });
    if (!resp.ok) {
      throw new UnauthorizedException('Unable to reach JWKS endpoint');
    }

    const body = (await resp.json()) as { keys?: JwkEntry[] };
    const next = new Map<string, KeyObject>();
    for (const jwk of body.keys ?? []) {
      if (jwk.kty === 'RSA' && jwk.kid && jwk.n && jwk.e) {
        next.set(jwk.kid, createPublicKey({ key: jwk as unknown as CryptoJsonWebKey, format: 'jwk' }));
      }
    }
    this.cachedKeys = next;
    this.fetchedAt = now;
  }

  private formatError(err: unknown): string {
    if (err instanceof Error) {
      return err.message;
    }
    if (typeof err === 'string') {
      return err;
    }
    return 'unknown error';
  }
}
