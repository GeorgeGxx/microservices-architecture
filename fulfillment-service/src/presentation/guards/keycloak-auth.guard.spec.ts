import { createSign, generateKeyPairSync } from 'node:crypto';
import { ExecutionContext, UnauthorizedException } from '@nestjs/common';
import { KeycloakAuthGuard } from './keycloak-auth.guard';

function encodeBase64Url(value: string | Buffer): string {
  return Buffer.from(value).toString('base64url');
}

describe('KeycloakAuthGuard', () => {
  const originalEnvironment = { ...process.env };
  const originalFetch = global.fetch;
  let fetchCalls = 0;
  const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const jwk = publicKey.export({ format: 'jwk' });

  const createToken = (algorithm = 'RS256', issuer = 'http://keycloak:8181/realms/microservices-realm') => {
    const header = encodeBase64Url(JSON.stringify({ alg: algorithm, kid: 'test-key' }));
    const payload = encodeBase64Url(JSON.stringify({
      exp: Math.floor(Date.now() / 1000) + 60,
      iss: issuer,
      sub: 'test-user',
    }));
    const signingInput = `${header}.${payload}`;
    const signer = createSign('RSA-SHA256');
    signer.update(signingInput);
    signer.end();
    return `${signingInput}.${signer.sign(privateKey).toString('base64url')}`;
  };

  const createContext = (authorization: string) => ({
    switchToHttp: () => ({ getRequest: () => ({ headers: { authorization } }) }),
  }) as unknown as ExecutionContext;

  beforeEach(() => {
    fetchCalls = 0;
    process.env.SECURITY_ENABLED = 'true';
    process.env.KEYCLOAK_ISSUER_URI = 'http://keycloak:8181/realms/microservices-realm/';
    process.env.KEYCLOAK_JWT_URI = 'http://keycloak.auth.svc.cluster.local:8181/realms/microservices-realm/protocol/openid-connect/certs';
    global.fetch = (async () => {
      fetchCalls += 1;
      return {
        ok: true,
        json: async () => ({ keys: [{ kty: 'RSA', kid: 'test-key', n: jwk.n, e: jwk.e }] }),
      } as Response;
    }) as typeof fetch;
  });

  afterAll(() => {
    process.env = originalEnvironment;
    global.fetch = originalFetch;
  });

  it('accepts a valid Keycloak token from an explicitly configured in-cluster endpoint', async () => {
    const guard = new KeycloakAuthGuard();
    await expect(guard.canActivate(createContext(`Bearer ${createToken()}`))).resolves.toBe(true);
    expect(fetchCalls).toBe(1);
  });

  it('uses cached signing keys for subsequent requests', async () => {
    const guard = new KeycloakAuthGuard();
    const context = createContext(`Bearer ${createToken()}`);
    await guard.canActivate(context);
    await guard.canActivate(context);
    expect(fetchCalls).toBe(1);
  });

  it('rejects non-RS256 algorithms before fetching keys', async () => {
    const guard = new KeycloakAuthGuard();
    await expect(guard.canActivate(createContext(`Bearer ${createToken('HS256')}`))).rejects.toThrow(UnauthorizedException);
    expect(fetchCalls).toBe(0);
  });

  it('rejects an insecure JWKS URL for a non-local host', async () => {
    process.env.KEYCLOAK_JWT_URI = 'http://identity.example.com/certs';
    const guard = new KeycloakAuthGuard();
    await expect(guard.canActivate(createContext(`Bearer ${createToken()}`))).rejects.toThrow(/must use HTTPS/);
    expect(fetchCalls).toBe(0);
  });

  it('rejects missing bearer credentials', async () => {
    const guard = new KeycloakAuthGuard();
    await expect(guard.canActivate(createContext(''))).rejects.toThrow(/Missing or invalid Authorization/);
  });
});
