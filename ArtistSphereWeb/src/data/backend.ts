// Firebase setup, the Cloud Function caller, and errors written for people.

import { initializeApp } from "firebase/app";
import { type AppCheck, ReCaptchaEnterpriseProvider, initializeAppCheck } from "firebase/app-check";
import { browserLocalPersistence, getAuth, setPersistence } from "firebase/auth";
import { FirestoreError, initializeFirestore, persistentLocalCache, persistentMultipleTabManager } from "firebase/firestore";
import { FunctionsError, getFunctions, httpsCallable } from "firebase/functions";
import { getStorage } from "firebase/storage";
import { firebaseConfig, recaptchaEnterpriseKey } from "../config";

export const app = initializeApp(firebaseConfig);

// App Check proves requests come from the real Artist Sphere site, so nobody can hit the Firebase
// project with a script. On localhost a debug token is used instead: it's printed in the console,
// to add under Firebase console → App Check → Artist Sphere Web → Manage debug tokens.
const local = location.hostname === "localhost" || location.hostname === "127.0.0.1";
if (local) (self as unknown as { FIREBASE_APPCHECK_DEBUG_TOKEN: boolean }).FIREBASE_APPCHECK_DEBUG_TOKEN = true;
export const appCheckOn = local || recaptchaEnterpriseKey !== "";
/** For plain HTTP requests that need an App Check token (the map tiles in data/places.ts). */
export const appCheck: AppCheck | null = appCheckOn
  ? initializeAppCheck(app, {
    provider: new ReCaptchaEnterpriseProvider(recaptchaEnterpriseKey || "debug"),
    isTokenAutoRefreshEnabled: true,
  })
  : null;

export const auth = getAuth(app);
setPersistence(auth, browserLocalPersistence).catch(() => {});

// Firestore keeps a copy in the browser, so the app opens instantly and works for a while offline.
export const db = initializeFirestore(app, {
  localCache: persistentLocalCache({ tabManager: persistentMultipleTabManager() }),
});
export const storage = getStorage(app);
const functions = getFunctions(app, "us-central1");

/** An error with a message written for people. */
export class MarketError extends Error {}

const UNREACHABLE = "Artist Sphere isn't reachable right now. Check your connection and try again.";

/** Calls a Cloud Function. Its error messages are written for people ("Give the event a name."). */
export async function call<T = Record<string, any>>(name: string, data: Record<string, unknown> = {}, unreachable = UNREACHABLE): Promise<T> {
  try {
    const r = await httpsCallable(functions, name, { timeout: 60_000 })(data);
    return (r.data ?? {}) as T;
  } catch (e) {
    if (e instanceof FunctionsError) {
      const code = e.code.replace(/^functions\//, "");
      if (code === "unauthenticated" && !appCheckOn) {
        throw new MarketError("Payments, tickets and map search aren't switched on for the web version yet. Use the iPhone or Android app for now.");
      }
      if (code === "unavailable" || code === "internal") throw new MarketError(unreachable);
      throw new MarketError(e.message || unreachable);
    }
    throw new MarketError(unreachable);
  }
}

/** Firestore's "permission denied" etc. as a sentence for people. */
export function friendly(e: unknown): string {
  // A missing or still-building index (checked by text too, in case the error came from another copy of the SDK).
  if (e instanceof Error && /requires an index|index is currently building/i.test(e.message)) return "Artist Sphere is updating. Try again in a few minutes.";
  if (e instanceof FirestoreError) {
    if (e.code === "permission-denied") return "Artist Sphere didn't allow that. If you just changed your profile, try again in a moment.";
    if (e.code === "unavailable") return UNREACHABLE;
    if (e.code === "failed-precondition" && /index/i.test(e.message)) return "Artist Sphere is updating. Try again in a few minutes.";
    return e.message || "Something went wrong.";
  }
  if (e && typeof e === "object" && "code" in e && typeof (e as { code: unknown }).code === "string") {
    const code = (e as { code: string }).code;
    const authMessages: Record<string, string> = {
      "auth/invalid-credential": "That email and password don't match. Try again, or tap Forgot password.",
      "auth/wrong-password": "That email and password don't match. Try again, or tap Forgot password.",
      "auth/user-not-found": "There's no account with that email. Tap I'm new here to make one.",
      "auth/email-already-in-use": "There's already an account with that email. Tap I already have an account.",
      "auth/weak-password": "Use a password with at least 8 characters.",
      "auth/invalid-email": "That email doesn't look right.",
      "auth/too-many-requests": "Too many tries. Wait a few minutes and try again.",
      "auth/popup-blocked": "Your browser blocked the sign-in window. Allow pop-ups for artistsphere.app and try again.",
      "auth/popup-closed-by-user": "The sign-in window was closed before it finished.",
      "auth/cancelled-popup-request": "The sign-in window was closed before it finished.",
      "auth/network-request-failed": UNREACHABLE,
      "auth/requires-recent-login": "For safety, sign out and back in, then try again.",
      "auth/operation-not-allowed": "That way of signing in isn't switched on yet. Use email for now.",
      "storage/unauthorized": "That file is too big or isn't a type Artist Sphere can use.",
    };
    if (authMessages[code]) return authMessages[code];
  }
  if (e instanceof Error) return e.message || "Something went wrong.";
  return "Something went wrong.";
}

/** Runs `f`, ignoring failures (for best-effort background work). */
export async function quietly<T>(f: () => Promise<T>): Promise<T | undefined> {
  try {
    return await f();
  } catch {
    return undefined;
  }
}

/** Local settings, per browser. */
export const prefs = {
  get(k: string): string | null {
    try { return localStorage.getItem("as." + k); } catch { return null; }
  },
  set(k: string, v: string | null) {
    try {
      if (v == null) localStorage.removeItem("as." + k);
      else localStorage.setItem("as." + k, v);
    } catch { /* private mode */ }
  },
};
