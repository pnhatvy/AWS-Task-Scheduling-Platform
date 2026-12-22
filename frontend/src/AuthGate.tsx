import { useEffect, useState } from "react";
import type { ReactNode } from "react";
import type { User } from "oidc-client-ts";
import { initializeAuth, signIn, signOut, subscribeToSession } from "./auth";
import "./App.css";

type AuthGateProps = {
  children: ReactNode;
};

export default function AuthGate({ children }: AuthGateProps) {
  const [user, setUser] = useState<User | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    let unsubscribe: (() => void) | undefined;

    initializeAuth()
      .then((currentUser) => {
        if (!active) return;

        unsubscribe = subscribeToSession((nextUser) => {
          setUser(nextUser);
          setBusy(false);
        });

        setUser(currentUser);
        setLoading(false);
      })
      .catch(() => {
        if (!active) return;

        setError(
          "Could not initialize sign-in. Check the frontend configuration and try signing in again.",
        );
        setLoading(false);
      });

    return () => {
      active = false;
      unsubscribe?.();
    };
  }, []);

  async function handleSignIn() {
    setBusy(true);
    setError(null);

    try {
      await signIn();
    } catch {
      setError(
        "Could not start sign-in. Check your connection and authentication configuration.",
      );
      setBusy(false);
    }
  }

  async function handleSignOut() {
    setBusy(true);
    setError(null);

    try {
      await signOut();
    } catch {
      setError("Could not complete sign-out. Please try again.");
      setBusy(false);
    }
  }

  if (loading) {
    return (
      <main className="content" style={{ maxWidth: 560, margin: "64px auto" }}>
        <section className="panel">
          <div className="empty-state" role="status">
            <h2>Checking your session</h2>
            <p>Please wait while sign-in is completed.</p>
          </div>
        </section>
      </main>
    );
  }

  if (!user) {
    return (
      <main className="content" style={{ maxWidth: 560, margin: "64px auto" }}>
        <section className="panel">
          <div className="empty-state">
            <h1>Task Scheduling Platform</h1>
            <p>Sign in to access your scheduling workspace.</p>

            {error && (
              <p role="alert" style={{ color: "#b91c1c" }}>
                {error}
              </p>
            )}

            <button
              type="button"
              className="primary-button"
              disabled={busy}
              onClick={() => void handleSignIn()}
              style={{ marginTop: 16 }}
            >
              {busy ? "Redirecting…" : "Sign in"}
            </button>
          </div>
        </section>
      </main>
    );
  }

  const username = user.profile["cognito:username"];
  const displayName = typeof username === "string" ? username : "Demo account";

  return (
    <>
      <header
        aria-label="Account session"
        style={{
          display: "flex",
          flexWrap: "wrap",
          alignItems: "center",
          justifyContent: "space-between",
          gap: 12,
          padding: "12px 24px",
          background: "#fff",
          borderBottom: "1px solid #e2e8f0",
        }}
      >
        <span>
          Signed in as <strong>{displayName}</strong>
        </span>

        <button
          type="button"
          className="secondary-button"
          disabled={busy}
          onClick={() => void handleSignOut()}
        >
          {busy ? "Signing out…" : "Sign out"}
        </button>

        {error && (
          <p
            role="alert"
            style={{ width: "100%", color: "#b91c1c", margin: 0 }}
          >
            {error}
          </p>
        )}
      </header>

      {children}
    </>
  );
}
