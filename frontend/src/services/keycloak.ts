import Keycloak from 'keycloak-js';
import { UserProfile } from '../types';

const isBrowser = typeof window !== 'undefined';
const localFrontendHosts = new Set(['localhost', '127.0.0.1']);
const isLocalFrontend = isBrowser && localFrontendHosts.has(window.location.hostname);

function getKeycloakUrl(): string {
  if (!isBrowser) return 'http://localhost:8181';
  // Keep one canonical issuer for both localhost and 127.0.0.1 storefront URLs.
  if (isLocalFrontend) return `${window.location.protocol}//localhost:8181`;
  return window.location.origin;
}

const keycloakConfig = {
  // Local Compose/Minikube uses the dedicated forwarded Keycloak port. Behind
  // the shared Istio host, /realms, /resources, /admin, and /js are routed to
  // Keycloak at the origin root; there is no /auth context path.
  url: getKeycloakUrl(),
  realm: 'microservices-realm',
  clientId: 'microservices_frontend',
};

export const keycloak = isBrowser ? new Keycloak(keycloakConfig) : ({} as Keycloak);

let isInitialized = false;
let initializationInProgress: Promise<boolean> | null = null;
let tokenRefreshInProgress: Promise<boolean> | null = null;
const TOKEN_REFRESH_TIMEOUT_MS = 10_000;

export async function getValidAccessToken(fallbackToken?: string): Promise<string | undefined> {
  // A profile may still hold the token captured at login after Keycloak has
  // expired or cleared its session. Never send that stale token downstream.
  if (!keycloak.authenticated) return undefined;

  if (!tokenRefreshInProgress) {
    const refresh = keycloak.updateToken(30);
    tokenRefreshInProgress = new Promise<boolean>((resolve, reject) => {
      const timeoutId = window.setTimeout(() => {
        reject(new Error('Keycloak token refresh timed out. Please check your sign-in connection and try again.'));
      }, TOKEN_REFRESH_TIMEOUT_MS);

      refresh.then(
        (refreshed) => {
          window.clearTimeout(timeoutId);
          resolve(refreshed);
        },
        (error: unknown) => {
          window.clearTimeout(timeoutId);
          reject(error);
        }
      );
    }).finally(() => {
      tokenRefreshInProgress = null;
    });
  }

  await tokenRefreshInProgress;
  return keycloak.token || fallbackToken;
}

export async function initKeycloak(): Promise<boolean> {
  if (isInitialized) return keycloak.authenticated || false;
  if (initializationInProgress) return initializationInProgress;

  initializationInProgress = Promise.resolve()
    .then(() =>
      keycloak.init({
        onLoad: 'check-sso',
        silentCheckSsoRedirectUri: `${window.location.origin}/silent-check-sso.html`,
        pkceMethod: 'S256',
        checkLoginIframe: false,
      })
    )
    .then((authenticated) => {
      isInitialized = true;
      return authenticated;
    })
    .catch((err: unknown) => {
      // A failed initialization must remain retryable when the user starts login.
      console.warn('Keycloak SSO initialization failed:', err);
      return false;
    })
    .finally(() => {
      initializationInProgress = null;
    });

  return initializationInProgress;
}

export function getUserProfile(): UserProfile | null {
  if (!keycloak.authenticated || !keycloak.tokenParsed) {
    return null;
  }

  const parsed = keycloak.tokenParsed as Record<string, unknown>;
  const realmAccess = (parsed['realm_access'] as { roles?: string[] }) || {};
  const roles = realmAccess.roles || [];

  return {
    userId: (parsed['sub'] as string) || undefined,
    username: (parsed['preferred_username'] as string) || 'User',
    email: (parsed['email'] as string) || '',
    firstName: (parsed['given_name'] as string) || '',
    lastName: (parsed['family_name'] as string) || '',
    roles,
    isAdmin: roles.includes('ADMIN') || roles.includes('admin'),
    token: keycloak.token,
  };
}

export async function login(): Promise<void> {
  try {
    // Login must remain an explicit redirect even when the background
    // check-sso initialization is still pending or failed. Waiting on that
    // optional session check can make the user's click appear to do nothing.
    await keycloak.login({
      redirectUri: window.location.href,
    });
  } catch (e) {
    console.error('Login redirect failed:', e);
  }
}

export async function logout(): Promise<void> {
  try {
    await keycloak.logout({
      redirectUri: window.location.origin,
    });
  } catch (e) {
    console.error('Logout failed:', e);
  }
}
