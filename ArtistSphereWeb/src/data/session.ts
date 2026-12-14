// Who's signed in, and as what. A port of Session in data/Backend.kt.

import {
  EmailAuthProvider, OAuthProvider, createUserWithEmailAndPassword, deleteUser, onAuthStateChanged,
  reauthenticateWithCredential, reauthenticateWithPopup, sendPasswordResetEmail, signInWithEmailAndPassword,
  signInWithPopup, signOut as fbSignOut,
} from "firebase/auth";
import { arrayRemove, arrayUnion, deleteDoc, doc, getDoc, serverTimestamp, setDoc, updateDoc } from "firebase/firestore";
import { deleteObject, ref } from "firebase/storage";
import { type Role, profileCollection, roleLabel, roleOf } from "../logic/market";
import { auth, db, prefs, quietly, storage } from "./backend";
import { Store } from "./store";

export type SessionState = { kind: "loading" } | { kind: "signedOut" } | { kind: "ready"; uid: string; role: Role };

export const sessionState = new Store<SessionState>({ kind: "loading" });
export const blockedStore = new Store<Set<string>>(new Set());
/**
 * A fan's own city (private, on users/{uid}), so Discover shows what's near them first. Artists and
 * venues use the city on their public profile instead.
 */
export const cityStore = new Store<string>("");
/** Shown once, e.g. when someone signs in to an existing account of the other type. */
export const noticeStore = new Store<string | null>(null);

export const Session = {
  get uid(): string | null {
    const s = sessionState.get();
    return s.kind === "ready" ? s.uid : null;
  },
  get me(): string {
    return Session.uid ?? "";
  },
  get role(): Role {
    const s = sessionState.get();
    return s.kind === "ready" ? s.role : "artist";
  },
  get blocked(): Set<string> {
    return blockedStore.get();
  },
  /** The choice on the first screen, used when the account is new. */
  get chosenRole(): Role | null {
    return roleOf(prefs.get("chosenRole"));
  },
  set chosenRole(r: Role | null) {
    prefs.set("chosenRole", r);
  },
  get isAppleAccount(): boolean {
    return auth.currentUser?.providerData.some((p) => p.providerId === "apple.com") ?? false;
  },
  get email(): string | null {
    return auth.currentUser?.email ?? null;
  },

  start(onSignOut: () => Promise<void>) {
    beforeSignOut = onSignOut;
    onAuthStateChanged(auth, (u) => void userChanged(u?.uid ?? null));
  },

  async signIn(email: string, password: string, create: boolean) {
    const e = email.trim();
    if (create) await createUserWithEmailAndPassword(auth, e, password);
    else await signInWithEmailAndPassword(auth, e, password);
  },

  async resetPassword(email: string) {
    await sendPasswordResetEmail(auth, email.trim());
  },

  /** Sign in with Apple, in a popup (Firebase's Apple provider; README → Artist Sphere on the web). */
  async signInWithApple() {
    const provider = new OAuthProvider("apple.com");
    provider.addScope("email");
    provider.addScope("name");
    await signInWithPopup(auth, provider);
  },

  async signOut() {
    // Remove this browser from the account's push list first, while the rules still allow it.
    await quietly(beforeSignOut);
    await fbSignOut(auth);
  },

  async block(other: string) {
    const uid = Session.uid;
    if (!uid) return;
    await updateDoc(doc(db, "users", uid), { blocked: arrayUnion(other) });
    blockedStore.set(new Set([...blockedStore.get(), other]));
  },

  /** A fan's city, for Discover. Up to 80 characters (firebase/firestore.rules). */
  async setCity(value: string) {
    const uid = Session.uid;
    const v = value.trim().slice(0, 80);
    if (!uid || v === cityStore.get()) return;
    await updateDoc(doc(db, "users", uid), { city: v });
    cityStore.set(v);
  },

  async unblock(other: string) {
    const uid = Session.uid;
    if (!uid) return;
    await updateDoc(doc(db, "users", uid), { blocked: arrayRemove(other) });
    const next = new Set(blockedStore.get());
    next.delete(other);
    blockedStore.set(next);
  },

  /** Deleting the account (the app stores require it in the app; the web matches). */
  async deleteAccount(password: string | null, cleanup: (uid: string, role: Role) => Promise<void>) {
    const user = auth.currentUser;
    const s = sessionState.get();
    if (!user || s.kind !== "ready") return;
    if (Session.isAppleAccount) await reauthenticateWithPopup(user, new OAuthProvider("apple.com"));
    else if (password != null && user.email) await reauthenticateWithCredential(user, EmailAuthProvider.credential(user.email, password));
    await quietly(() => deleteObject(ref(storage, `profiles/${s.uid}/photo.jpg`)));
    await cleanup(s.uid, s.role);
    const profiles = profileCollection(s.role);
    if (profiles) await deleteDoc(doc(db, profiles, s.uid));
    else await quietly(() => deleteDoc(doc(db, "fans", s.uid)));
    await deleteDoc(doc(db, "users", s.uid));
    await deleteUser(user);
    Session.chosenRole = null;
  },
};

let beforeSignOut: () => Promise<void> = async () => {};

async function userChanged(uid: string | null) {
  if (!uid) {
    sessionState.set({ kind: "signedOut" });
    blockedStore.set(new Set());
    cityStore.set("");
    return;
  }
  const cur = sessionState.get();
  if (cur.kind === "ready" && cur.uid === uid) return;
  sessionState.set({ kind: "loading" });
  const userRef = doc(db, "users", uid);
  try {
    const snap = await getDoc(userRef);
    const role = roleOf(snap.get("role"));
    const chosen = Session.chosenRole;
    if (role) {
      if (chosen && chosen !== role) {
        const r = roleLabel(role).toLowerCase(), c = roleLabel(chosen).toLowerCase();
        noticeStore.set(`This is a ${r} account, so Artist Sphere opened the ${r} side. Use a different email or Apple ID for a separate ${c} account.`);
      }
      const blocked = snap.get("blocked");
      blockedStore.set(new Set(Array.isArray(blocked) ? blocked.filter((x: unknown) => typeof x === "string") : []));
      const city = snap.get("city");
      cityStore.set(typeof city === "string" ? city : "");
      Session.chosenRole = role;
      sessionState.set({ kind: "ready", uid, role });
    } else if (chosen) {
      await setDoc(userRef, { role: chosen, blocked: [], createdAt: serverTimestamp() });
      blockedStore.set(new Set());
      sessionState.set({ kind: "ready", uid, role: chosen });
    } else {
      // Signed in without picking a side (an old tab): go back and pick one.
      await fbSignOut(auth);
    }
  } catch (e) {
    noticeStore.set(`Couldn't load your account: ${e instanceof Error ? e.message : e}`);
    await fbSignOut(auth);
  }
}
