// Push notifications for messages, likes, comments, follows, reviews, bookings and payments. The
// Cloud Functions in firebase/functions/index.js send them to every device listed under
// users/{uid}/devices/{fcmToken}; this keeps this browser's entry up to date. A port of data/Push.kt.
//
// The service worker (public/sw.js) shows them while the app is closed or in the background.

import { deleteDoc, doc, getDocs, collection, serverTimestamp, setDoc } from "firebase/firestore";
import { deleteToken, getMessaging, getToken, isSupported } from "firebase/messaging";
import { vapidKey } from "../config";
import { app, db, quietly } from "./backend";
import { Store } from "./store";

let uid: string | null = null;
let token: string | null = null;

export const pushAvailable = new Store(false);
export const pushPermission = new Store<NotificationPermission>(typeof Notification === "undefined" ? "denied" : Notification.permission);

/** The app's service worker (offline start, pushes, reminders). */
export async function serviceWorker(): Promise<ServiceWorkerRegistration | null> {
  if (!("serviceWorker" in navigator)) return null;
  // "/app" (no slash) needs the Service-Worker-Allowed header, which the website sends
  // (firebase.json). Vite's dev server doesn't send it for public files, so fall back to "/app/".
  try {
    return await navigator.serviceWorker.register("/app/sw.js", { scope: "/app" });
  } catch {
    try {
      return await navigator.serviceWorker.register("/app/sw.js", { scope: "/app/" });
    } catch {
      return null;
    }
  }
}

const device = (u: string, t: string) => doc(db, "users", u, "devices", t);

export const Push = {
  /** After sign-in: registers this browser for the account if notifications are already allowed. */
  async start(u: string) {
    uid = u;
    pushAvailable.set(vapidKey !== "" && (await quietly(isSupported)) === true);
    if (pushPermission.get() === "granted") await Push.sync();
  },

  /** Asks to show notifications (from a click, as browsers require), then registers. */
  async enable(): Promise<boolean> {
    if (typeof Notification === "undefined") return false;
    const p = await Notification.requestPermission();
    pushPermission.set(p);
    if (p !== "granted") return false;
    await Push.sync();
    return true;
  },

  async sync() {
    if (!uid || !pushAvailable.get()) return;
    const reg = await serviceWorker();
    if (!reg) return;
    const t = await quietly(() => getToken(getMessaging(app), { vapidKey, serviceWorkerRegistration: reg }));
    if (!t) return;
    token = t;
    await quietly(() => setDoc(device(uid!, t), { platform: "web", updatedAt: serverTimestamp() }));
  },

  /** Before signing out (while still signed in, so the rules allow it). */
  async stop() {
    if (uid && token) {
      const u = uid, t = token;
      await quietly(() => deleteDoc(device(u, t)));
      await quietly(() => deleteToken(getMessaging(app)));
    }
    uid = null;
    token = null;
  },

  /** Deleting the account: every device's entry goes, not just this one's. */
  async forgetAll(u: string) {
    const snap = await quietly(() => getDocs(collection(db, "users", u, "devices")));
    for (const d of snap?.docs ?? []) await quietly(() => deleteDoc(d.ref));
    uid = null;
    token = null;
  },
};

/** Shows a notification through the service worker (works in installed desktop apps too). */
export async function notifyLocal(title: string, body: string, tag: string) {
  if (typeof Notification === "undefined" || Notification.permission !== "granted") return;
  const reg = await serviceWorker();
  if (reg) await quietly(() => reg.showNotification(title, { body, tag, icon: "/app/icons/icon-512.png" }));
  else new Notification(title, { body, tag });
}
