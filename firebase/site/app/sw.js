// Artist Sphere's service worker (artistsphere.app/app/sw.js). It does three things:
//  1. Lets the installed app open without a connection (the app's files are kept here; the data is
//     kept by Firestore in the browser).
//  2. Shows push notifications from the Cloud Functions (Firebase Cloud Messaging) when the app is
//     closed or in the background.
//  3. Opens the app when a notification is clicked.
// No Firebase code is loaded here: FCM's web push payload is read directly.

const CACHE = "artistsphere-app-v2";
const SHELL = ["/app", "/app/manifest.webmanifest", "/app/icons/icon-512.png", "/app/mark.svg", "/app/archivo-latin.woff2"];

self.addEventListener("install", (event) => {
  event.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) if (key !== CACHE) await caches.delete(key);
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", (event) => {
  const req = event.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);
  if (url.origin !== location.origin || !(url.pathname === "/app" || url.pathname.startsWith("/app/"))) return;
  if (url.pathname === "/app/sw.js") return;

  // Pages: the network first (so updates arrive), the saved copy when offline.
  if (req.mode === "navigate") {
    event.respondWith((async () => {
      try {
        const res = await fetch(req);
        const c = await caches.open(CACHE);
        await c.put("/app", res.clone());
        return res;
      } catch {
        return (await caches.match("/app")) || Response.error();
      }
    })());
    return;
  }

  // Built files have their contents' hash in the name, so a saved copy is always right.
  if (url.pathname.startsWith("/app/assets/") || SHELL.includes(url.pathname)) {
    event.respondWith((async () => {
      const hit = await caches.match(req);
      if (hit) return hit;
      const res = await fetch(req);
      if (res.ok) (await caches.open(CACHE)).put(req, res.clone());
      return res;
    })());
  }
});

// Pushes from firebase/functions/index.js: { notification: { title, body }, data: {...} }.
self.addEventListener("push", (event) => {
  let payload = {};
  try { payload = event.data ? event.data.json() : {}; } catch { payload = {}; }
  const n = payload.notification || {};
  const data = payload.data || {};
  const title = n.title || "Artist Sphere";
  event.waitUntil((async () => {
    // While Artist Sphere is open and in front, the badges update live; no pop-up needed.
    const open = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    if (open.some((c) => c.visibilityState === "visible" && c.focused)) return;
    await self.registration.showNotification(title, {
      body: n.body || "",
      icon: "/app/icons/icon-512.png",
      tag: data.chatId || data.bookingId || data.paymentId || undefined,
      data: { url: data.type === "payment" ? "/app/pay" : "/app" },
    });
  })());
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const url = (event.notification.data && event.notification.data.url) || "/app";
  event.waitUntil((async () => {
    const wins = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    const app = wins.find((w) => new URL(w.url).pathname.startsWith("/app"));
    if (app) return app.focus();
    return self.clients.openWindow(url);
  })());
});
