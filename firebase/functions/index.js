// Artist Sphere's Cloud Functions: push notifications, plus payments (payments.js) and tickets
// (tickets.js).
//
// Each push function runs when the app writes a message, a notice in activity/, or a booking
// change, and sends a push to the other person's phones.
//
// Phones and browsers register under users/{uid}/devices/{fcmToken} (GigBook/Market/Push.swift,
// Android's data/Push.kt, and the web app's src/data/push.ts).
// Pushes reach iPhones only after the APNs key is uploaded in the Firebase console
// (Project settings → Cloud Messaging → Apple app configuration).
//
// Deploy: `npx firebase-tools deploy --only functions` from firebase/.

const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const { setGlobalOptions, logger } = require("firebase-functions/v2");
const { onDocumentCreated, onDocumentUpdated } = require("firebase-functions/v2/firestore");

initializeApp();
const db = getFirestore();

// The database is in nam5; a small cap keeps a runaway loop from running up the bill.
setGlobalOptions({ region: "us-central1", maxInstances: 10, memory: "256MiB" });

const clip = (s, n) => {
  const t = String(s || "").trim();
  return t.length > n ? t.slice(0, n - 1) + "…" : t;
};

/** True if `uid` has blocked `other`: then they get no pushes from them. */
async function hasBlocked(uid, other) {
  const snap = await db.doc(`users/${uid}`).get();
  return (snap.get("blocked") || []).includes(other);
}

/** Sends to every phone `to` is signed in on, and forgets phones that have gone away. */
async function push(to, from, title, body, data) {
  if (!to || to === from) return;
  if (from && (await hasBlocked(to, from))) return;
  const devices = await db.collection(`users/${to}/devices`).limit(20).get();
  const tokens = devices.docs.map((d) => d.id);
  if (tokens.length === 0) return;

  const res = await getMessaging().sendEachForMulticast({
    tokens,
    notification: { title: clip(title, 80), body: clip(body, 180) },
    data: Object.fromEntries(Object.entries(data || {}).map(([k, v]) => [k, String(v)])),
    apns: { payload: { aps: { sound: "default" } } },
    // Browsers (the web app): clicking the notification opens Artist Sphere.
    webpush: { fcmOptions: { link: data && data.type === "payment" ? "https://artistsphere.app/app/pay" : "https://artistsphere.app/app" } },
  });

  const gone = [];
  res.responses.forEach((r, i) => {
    const code = r.error && r.error.code;
    if (code === "messaging/registration-token-not-registered" || code === "messaging/invalid-registration-token") {
      gone.push(devices.docs[i].ref.delete());
    } else if (r.error) {
      logger.warn("push failed", { to, code });
    }
  });
  await Promise.all(gone);
}

// Direct messages.
exports.onChatMessage = onDocumentCreated("chats/{cid}/messages/{mid}", async (event) => {
  const m = event.data && event.data.data();
  if (!m) return;
  const chat = (await db.doc(`chats/${event.params.cid}`).get()).data();
  if (!chat) return;
  const to = (chat.members || []).find((u) => u !== m.from);
  const name = (chat.names || {})[m.from] || "New message";
  await push(to, m.from, name, m.text, { type: "chat", chatId: event.params.cid });
});

// Likes, comments, follows and reviews.
exports.onActivity = onDocumentCreated("activity/{aid}", async (event) => {
  const a = event.data && event.data.data();
  if (!a) return;
  const name = a.fromName || "Someone";
  const what = {
    like: "liked your post",
    comment: a.text ? `commented: ${a.text}` : "commented on your post",
    follow: "started following you",
    review: a.stars ? `left you a ${a.stars}-star review` : "left you a review",
  }[a.kind];
  if (!what) return;
  await push(a.to, a.from, "Artist Sphere", `${name} ${what}`, { type: "activity", kind: a.kind, postId: a.postId || "", from: a.from });
});

// A new booking request (a venue asking an artist) or pitch (an artist asking a venue).
exports.onBookingCreated = onDocumentCreated("bookings/{id}", async (event) => {
  const b = event.data && event.data.data();
  if (!b) return;
  const venueAsked = b.lastBy === b.venueId;
  const to = venueAsked ? b.artistId : b.venueId;
  const body = venueAsked
    ? `${b.venueName} wants to book you`
    : `${b.artistName} wants to play at ${b.venueName}`;
  await push(to, b.lastBy, "New booking request", body, { type: "booking", bookingId: event.params.id });
});

// Accepted, declined, countered or cancelled.
exports.onBookingUpdated = onDocumentUpdated("bookings/{id}", async (event) => {
  const before = event.data.before.data();
  const b = event.data.after.data();
  if (!b || !before || before.status === b.status && before.offer === b.offer && String(before.date) === String(b.date)) return;
  const to = b.lastBy === b.venueId ? b.artistId : b.venueId;
  const who = b.lastBy === b.venueId ? b.venueName : b.artistName;
  // A venue doesn't "accept": it books the artist who pitched it, or agrees to their counter price.
  const venueBooked = b.lastBy === b.venueId
    ? (before.status === "countered" ? `${who} agreed to your price. You're booked!` : `${who} booked you!`)
    : null;
  const text = {
    accepted: venueBooked || `${who} accepted. You're booked!`,
    declined: `${who} declined the booking.`,
    countered: `${who} sent a counter offer.`,
    cancelled: `${who} cancelled the booking.`,
  }[b.status];
  if (!text) return;
  await push(to, b.lastBy, "Booking update", text, { type: "booking", bookingId: event.params.id });
});

// Ticket sales for artists' and venues' events (Stripe Checkout on the website). See tickets.js.
const tickets = require("./tickets")({ db, push });
Object.assign(exports, tickets.functions);

// Payments between artists and venues (Stripe Connect). See payments.js. Its Stripe webhook also
// passes ticket checkouts, refunds and disputes to tickets.js.
Object.assign(exports, require("./payments")({ db, push, onTicketEvent: tickets.onTicketEvent }));

// Venue search, venues near a spot, driving miles and map tiles for the Android and web apps (Google
// Maps; the iPhone uses Apple Maps). See places.js.
Object.assign(exports, require("./places")({ db }));

// Venues claiming the pages we made for them from public listings (artistsphere.app/claim). See claim.js.
Object.assign(exports, require("./claim")({ db }));

// Messages inside a booking.
exports.onBookingMessage = onDocumentCreated("bookings/{id}/messages/{mid}", async (event) => {
  const m = event.data && event.data.data();
  if (!m) return;
  const b = (await db.doc(`bookings/${event.params.id}`).get()).data();
  if (!b) return;
  const to = m.from === b.venueId ? b.artistId : b.venueId;
  const name = m.from === b.venueId ? b.venueName : b.artistName;
  await push(to, m.from, name, m.text, { type: "booking", bookingId: event.params.id });
});
