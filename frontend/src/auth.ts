import { UserManager, WebStorageStateStore } from "oidc-client-ts";
import type { User } from "oidc-client-ts";

type AuthConfiguration = {
  authority: string;
  clientId: string;
  domain: string;
  redirectUri: string;
  logoutUri: string;
};

let userManager: UserManager | undefined;
let initialization: Promise<User | null> | undefined;

function required(value: unknown, name: string): string {
  if (typeof value !== "string" || !value.trim()) {
    throw new Error(`Missing ${name}. Check frontend/.env.local.`);
  }

  return value.trim();
}

function getConfiguration(): AuthConfiguration {
  const configuration = {
    authority: required(
      import.meta.env.VITE_AUTH_AUTHORITY,
      "VITE_AUTH_AUTHORITY",
    ),
    clientId: required(
      import.meta.env.VITE_AUTH_CLIENT_ID,
      "VITE_AUTH_CLIENT_ID",
    ),
    domain: required(import.meta.env.VITE_AUTH_DOMAIN, "VITE_AUTH_DOMAIN"),
    redirectUri: required(
      import.meta.env.VITE_AUTH_REDIRECT_URI,
      "VITE_AUTH_REDIRECT_URI",
    ),
    logoutUri: required(
      import.meta.env.VITE_AUTH_POST_LOGOUT_REDIRECT_URI,
      "VITE_AUTH_POST_LOGOUT_REDIRECT_URI",
    ),
  };

  const authority = new URL(configuration.authority);
  const domain = new URL(configuration.domain);
  const redirect = new URL(configuration.redirectUri);
  const logout = new URL(configuration.logoutUri);

  if (authority.protocol !== "https:" || domain.protocol !== "https:") {
    throw new Error("Cognito authority and domain must use HTTPS.");
  }

  if (
    redirect.origin !== window.location.origin ||
    logout.origin !== window.location.origin
  ) {
    throw new Error(
      `Open the frontend at ${redirect.origin} to use this login configuration.`,
    );
  }

  return configuration;
}

function getUserManager(): UserManager {
  if (!userManager) {
    const configuration = getConfiguration();

    userManager = new UserManager({
      authority: configuration.authority,
      client_id: configuration.clientId,
      redirect_uri: configuration.redirectUri,
      post_logout_redirect_uri: configuration.logoutUri,
      response_type: "code",
      scope: "openid",
      disablePKCE: false,
      loadUserInfo: false,
      automaticSilentRenew: false,
      monitorSession: false,
      userStore: new WebStorageStateStore({
        store: window.sessionStorage,
      }),
      stateStore: new WebStorageStateStore({
        store: window.sessionStorage,
      }),
    });
  }

  return userManager;
}

async function loadSession(): Promise<User | null> {
  const manager = getUserManager();
  const configuration = getConfiguration();
  const callbackPath = new URL(configuration.redirectUri).pathname;

  let user: User | null;

  if (window.location.pathname === callbackPath) {
    try {
      user = await manager.signinRedirectCallback();
    } finally {
      // Remove the authorization response from the address bar.
      window.history.replaceState(null, "", "/");
    }
  } else {
    user = await manager.getUser();
  }

  if (user && !user.expired) {
    return user;
  }

  await manager.removeUser();
  return null;
}

export function initializeAuth(): Promise<User | null> {
  // React StrictMode may run the effect twice.
  // Share one operation so the authorization code is exchanged only once.
  initialization ??= loadSession();

  return initialization;
}

export function subscribeToSession(
  onChange: (user: User | null) => void,
): () => void {
  const manager = getUserManager();

  const removeLoaded = manager.events.addUserLoaded((user) => {
    onChange(user.expired ? null : user);
  });

  const removeUnloaded = manager.events.addUserUnloaded(() => {
    onChange(null);
  });

  const removeExpired = manager.events.addAccessTokenExpired(() => {
    onChange(null);
  });

  return () => {
    removeLoaded();
    removeUnloaded();
    removeExpired();
  };
}

export async function signIn(): Promise<void> {
  const manager = getUserManager();

  await manager.clearStaleState();
  await manager.signinRedirect();
}

export async function signOut(): Promise<void> {
  const manager = getUserManager();
  const configuration = getConfiguration();

  const logoutUrl = new URL("/logout", configuration.domain);
  logoutUrl.searchParams.set("client_id", configuration.clientId);
  logoutUrl.searchParams.set("logout_uri", configuration.logoutUri);

  await manager.removeUser();
  window.location.assign(logoutUrl.toString());
}
export async function getAccessToken(): Promise<string> {
  const manager = getUserManager();
  const user = await manager.getUser();

  if (!user || user.expired || !user.access_token) {
    await manager.removeUser();
    throw new Error("Your session has expired. Please sign in again.");
  }

  return user.access_token;
}

export async function clearAuthSession(): Promise<void> {
  await getUserManager().removeUser();
}