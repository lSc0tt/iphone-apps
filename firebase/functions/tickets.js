// Artist Sphere tickets: artists and venues sell tickets to their shows, and the host scans them at
// the door in the app. People buy them two ways:
//   in the app   ticketsBuy starts a PaymentIntent and the app pays it in Stripe's own payment
//                sheet (card or Apple Pay), without leaving the app. The tickets show in the app
//                (ticketsMine), with their QR codes.
//   on the web   artistsphere.app/e/<event> with Stripe Checkout, for people without the app (a
//                link shared on Instagram, a poster's QR code). No account needed.
//
// How the money moves: the same as Pay (payments.js). Each order is one payment, a
// destination charge to the host's Stripe Express account (payouts/{uid}). The buyer pays the
// ticket prices plus a service fee (Stripe's card fee + Artist Sphere's cut), so the host gets the
// full ticket price. Artist Sphere's cut is 5% + 99¢ a ticket: ticketQuote() in common.js (= PayMath.ticketQuote).
//
// Firestore (only these functions write; the rules make it read-only to the app):
//   events/{id}                  an event: title, date, place, ticket tiers, and per tier how many
//                                are sold and how many are held by buyers who are checking out
//   events/{id}/tickets/{code}   one ticket. The document ID is the secret in its QR code
//   ticketOrders/{id}            one purchase. The ID is also the secret in the buyer's ticket link
//                                (https://artistsphere.app/t/<id>), so it's 128 random bits
//   mail/{id}                    the buyer's email, sent by the Firebase "Trigger Email" extension
//                                if it's installed (README → Tickets). Until then the tickets
//                                still show on the page Stripe sends the buyer back to.
//
// Holds: starting checkout holds the tickets for 30 minutes (Stripe's shortest session). They're
// released when Stripe says the session expired, when the buyer taps Back on Stripe's page or
// closes the app's payment sheet, or by the next checkout for the same event if Stripe's message
// never came (an app order's PaymentIntent is cancelled first, so it can't be paid after the hold
// ends). So two people can never buy the last ticket.
//
// Security: the app's callables need sign-in and App Check. The website's API (ticketsApi, served
// on artistsphere.app/api/tickets/... through Hosting) can't use App Check without adding reCAPTCHA
// to the site, so it's same-origin only, checks every input, and is rate-limited per IP and per
// event. Stripe Radar screens the cards.

const crypto = require("node:crypto");
const QRCode = require("qrcode");
const { FieldValue, Timestamp } = require("firebase-admin/firestore");
const { logger } = require("firebase-functions/v2");
const { onCall, onRequest, HttpsError } = require("firebase-functions/v2/https");
const {
  STRIPE_SECRET_KEY, STRIPE_PUBLISHABLE_KEY, MAX_CENTS, ticketQuote, usd, stripe, isReady, limiter, requireUser, WEB_ORIGINS,
} = require("./common");

const SITE = "https://artistsphere.app";
const ALLOWED_ORIGINS = ["https://artistsphere.app", "https://artistsphere.web.app", "https://giga-451c3.web.app"];

// Same limits as TicketRules in GigBook/Logic/Tickets.swift: change both together.
const TITLE_LENGTH = 100;
const DETAILS_LENGTH = 2000;
const TIER_NAME_LENGTH = 60;
const TIER_DETAILS_LENGTH = 200;
const MAX_TIERS = 8;
const MIN_PRICE = 100; // $1
const MAX_PRICE = 100000; // $1,000 a ticket, so an order of 10 stays under MAX_CENTS
const MAX_CAPACITY = 100000;
const MAX_PER_ORDER = 10;
const MAX_DAYS_AHEAD = 730;
const BUYER_NAME_LENGTH = 80;
const HOLD_MINUTES = 30;
const STATUSES = ["onSale", "paused", "cancelled"];
const DEFAULT_TIME_ZONE = "America/New_York";

/** "Saturday, March 14, 2027 at 8:00 PM" where the event is. */
const eventTime = (e) =>
  e.startsAt.toDate().toLocaleString("en-US", { dateStyle: "full", timeStyle: "short", timeZone: e.timeZone || DEFAULT_TIME_ZONE });

// The apps' callables. The web app (artistsphere.app/app) calls them from the browser, so CORS allows
// Artist Sphere's own site (common.js); App Check is required either way.
const callable = { enforceAppCheck: true, cors: WEB_ORIGINS, secrets: [STRIPE_SECRET_KEY], timeoutSeconds: 30 };

const bad = (message) => new HttpsError("invalid-argument", message);
const isId = (s, max = 40) => typeof s === "string" && s.length > 0 && s.length <= max && /^[A-Za-z0-9_]+$/.test(s);
const text = (v, max) => (typeof v === "string" ? v.trim().slice(0, max) : "");
const newSecret = () => crypto.randomBytes(16).toString("hex"); // 32 hex characters, 128 bits
const isSecret = (s) => typeof s === "string" && /^[a-f0-9]{32}$/.test(s);
/** An app order's PaymentIntent that hasn't been paid yet, so it can still be cancelled. */
const UNPAID = ["requires_payment_method", "requires_confirmation", "requires_action"];
const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`;
const escapeHtml = (s) =>
  String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** What the QR code on a ticket says. TicketCode in Tickets.swift reads it. */
const qrText = (eventId, code) => `ASTIX1:${eventId}:${code}`;

// MARK: Plain logic (tested in test/tickets.test.js)

/** How many of a tier are left to sell. */
function available(event, tierId) {
  const tier = (event.tiers || []).find((t) => t.id === tierId);
  if (!tier) return 0;
  const sold = (event.sold || {})[tierId] || 0;
  const held = (event.held || {})[tierId] || 0;
  return Math.max(0, tier.capacity - sold - held);
}

/**
 * Checks an event from the app and returns the cleaned fields, or throws a message for the host.
 * `existing` is the saved event when editing: tiers that have sold (or are being bought) stay, and
 * their capacity can't drop below what's gone.
 */
function cleanEvent(d, existing, now = Date.now()) {
  if (!d || typeof d !== "object") throw bad("Nothing to save.");
  const title = text(d.title, TITLE_LENGTH);
  if (!title) throw bad("Give the event a name.");
  const details = text(d.details, DETAILS_LENGTH);

  if (!Number.isFinite(d.startsAt)) throw bad("Pick the date and time.");
  const startsAt = new Date(Math.round(d.startsAt));
  const moved = !existing || existing.startsAt.toMillis() !== startsAt.getTime();
  if (moved && startsAt.getTime() <= now) throw bad("The event has to be in the future.");
  if (startsAt.getTime() > now + MAX_DAYS_AHEAD * 86400000) throw bad("Events can be up to two years ahead.");
  // The host's phone's time zone, so the website and emails show the time it'll be there.
  let timeZone = typeof d.timeZone === "string" && d.timeZone ? d.timeZone.slice(0, 64) : DEFAULT_TIME_ZONE;
  try {
    new Intl.DateTimeFormat("en-US", { timeZone });
  } catch {
    timeZone = DEFAULT_TIME_ZONE;
  }

  const p = d.place;
  if (!p || typeof p !== "object") throw bad("Pick where it is on Apple Maps.");
  const place = {
    name: text(p.name, 120),
    address: text(p.address, 300),
    city: text(p.city, 80),
    latitude: Number(p.latitude),
    longitude: Number(p.longitude),
  };
  if (!place.name || !Number.isFinite(place.latitude) || !Number.isFinite(place.longitude)
    || Math.abs(place.latitude) > 90 || Math.abs(place.longitude) > 180
    || (place.latitude === 0 && place.longitude === 0)) {
    throw bad("Pick where it is on Apple Maps.");
  }

  if (!Array.isArray(d.tiers) || d.tiers.length === 0) throw bad("Add at least one kind of ticket.");
  if (d.tiers.length > MAX_TIERS) throw bad(`Up to ${MAX_TIERS} kinds of ticket.`);
  const seen = new Set();
  const tiers = d.tiers.map((t) => {
    if (!t || typeof t !== "object" || !isId(t.id) || seen.has(t.id)) throw bad("Something's wrong with the tickets. Try again.");
    seen.add(t.id);
    const name = text(t.name, TIER_NAME_LENGTH);
    if (!name) throw bad("Every kind of ticket needs a name, like General admission.");
    if (!Number.isInteger(t.price) || t.price < MIN_PRICE || t.price > MAX_PRICE) {
      throw bad(`${name}: tickets are ${usd(MIN_PRICE)} to ${usd(MAX_PRICE)}.`);
    }
    if (!Number.isInteger(t.capacity) || t.capacity < 1 || t.capacity > MAX_CAPACITY) {
      throw bad(`${name}: how many are for sale? (1 to ${MAX_CAPACITY.toLocaleString("en-US")})`);
    }
    return { id: t.id, name, price: t.price, capacity: t.capacity, details: text(t.details, TIER_DETAILS_LENGTH) };
  });

  const status = STATUSES.includes(d.status) ? d.status : "onSale";

  if (existing) {
    for (const old of existing.tiers || []) {
      const gone = ((existing.sold || {})[old.id] || 0) + ((existing.held || {})[old.id] || 0);
      if (gone === 0) continue;
      const kept = tiers.find((t) => t.id === old.id);
      if (!kept) throw bad(`${old.name} tickets have been sold, so it can't be removed. Lower how many are for sale instead.`);
      if (kept.capacity < gone) throw bad(`${plural(gone, "ticket has", "tickets have")} already gone for ${kept.name}, so there must be at least ${gone}.`);
    }
  }
  return { title, details, startsAt, timeZone, place, tiers, status };
}

/**
 * Prices an order: [{tierId, qty}] against the event. Returns the lines, the subtotal (what the
 * host gets), Stripe's fee and the total, or throws a message for the buyer.
 */
function priceOrder(event, items) {
  if (!Array.isArray(items) || items.length === 0 || items.length > MAX_TIERS) throw bad("Pick your tickets.");
  const lines = [];
  let count = 0;
  for (const it of items) {
    if (!it || !isId(it.tierId) || !Number.isInteger(it.qty) || it.qty < 0 || it.qty > MAX_PER_ORDER) throw bad("Pick your tickets.");
    if (it.qty === 0) continue;
    if (lines.some((l) => l.tierId === it.tierId)) throw bad("Pick your tickets.");
    const tier = (event.tiers || []).find((t) => t.id === it.tierId);
    if (!tier) throw bad("Those tickets aren't on sale anymore. Reload the page.");
    const left = available(event, tier.id);
    if (it.qty > left) {
      throw new HttpsError("failed-precondition", left === 0 ? `${tier.name} is sold out.` : `Only ${left} ${tier.name} left.`);
    }
    lines.push({ tierId: tier.id, name: tier.name, price: tier.price, qty: it.qty });
    count += it.qty;
  }
  if (count === 0) throw bad("Pick your tickets.");
  if (count > MAX_PER_ORDER) throw bad(`Up to ${MAX_PER_ORDER} tickets an order.`);
  const subtotal = lines.reduce((s, l) => s + l.price * l.qty, 0);
  if (subtotal > MAX_CENTS) throw bad("That order is too big. Split it into two.");
  const q = ticketQuote(subtotal, count);
  return { lines, count, subtotal, platform: q.platform, fee: q.fee, total: q.total };
}

/** The held/sold maps after `lines` move: by `delta` (+ or -) on `from` and the opposite on `to`. */
function shift(event, lines, from, to) {
  const out = { held: { ...(event.held || {}) }, sold: { ...(event.sold || {}) } };
  for (const l of lines) {
    if (from) out[from][l.tierId] = Math.max(0, (out[from][l.tierId] || 0) - l.qty);
    if (to) out[to][l.tierId] = (out[to][l.tierId] || 0) + l.qty;
  }
  return out;
}

/** What the website shows about an event (nothing private). */
function publicEvent(id, e, now = Date.now()) {
  const past = e.startsAt.toMillis() < now;
  return {
    id,
    title: e.title,
    details: e.details || "",
    startsAt: e.startsAt.toDate().toISOString(),
    timeZone: e.timeZone || DEFAULT_TIME_ZONE,
    place: e.place,
    hostName: e.hostName || "",
    hostRole: e.hostRole || "",
    status: past ? "past" : e.status,
    tiers: (e.tiers || []).map((t) => ({
      id: t.id, name: t.name, details: t.details || "", price: t.price, left: available(e, t.id),
      // What one ticket costs with every fee (the law says ticket prices must be shown all-in).
      allIn: ticketQuote(t.price, 1).total,
    })),
    maxPerOrder: MAX_PER_ORDER,
  };
}

module.exports = ({ db, push }) => {
  const { limit, limitBoth } = limiter(db);
  const hour = 3600 * 1000;

  const eventRef = (id) => db.doc(`events/${id}`);
  const orderRef = (id) => db.doc(`ticketOrders/${id}`);

  async function profile(uid) {
    const user = await db.doc(`users/${uid}`).get();
    const role = user.exists ? user.get("role") : "";
    if (role !== "artist" && role !== "venue") throw new HttpsError("failed-precondition", "Finish setting up your Artist Sphere account first.");
    const p = await db.doc(`${role === "artist" ? "artists" : "venues"}/${uid}`).get();
    if (!p.exists || !p.get("name")) throw new HttpsError("failed-precondition", "Set up your profile first (Profile tab).");
    return { role, name: String(p.get("name")).slice(0, 80), photoURL: String(p.get("photoURL") || "").slice(0, 300) };
  }

  async function hostEvent(uid, id) {
    if (!isId(id)) throw bad("Unknown event.");
    const snap = await eventRef(id).get();
    if (!snap.exists || snap.get("hostId") !== uid) throw new HttpsError("not-found", "Unknown event.");
    return snap;
  }

  // MARK: Hosts (the app)

  /** Creates or edits an event. Returns its ID. */
  const eventsSave = onCall(callable, async (req) => {
    const uid = requireUser(req);
    const d = req.data || {};
    await limitBoth(req, uid, "eventsSave", 60, 120);
    const host = await profile(uid);

    const id = d.id ? d.id : db.collection("events").doc().id;
    if (!isId(id)) throw bad("Unknown event.");

    // Putting tickets on sale needs a payout account; checkout checks again with Stripe.
    const wantsSale = d.status === "onSale" || d.status === undefined;
    if (wantsSale) {
      const payout = await db.doc(`payouts/${uid}`).get();
      if (!payout.exists || !payout.get("ready")) {
        throw new HttpsError("failed-precondition", "Set up payouts first (Pay tab → Set up payouts), so ticket money has somewhere to go. You can save it as Paused until then.");
      }
    }

    await db.runTransaction(async (t) => {
      const ref = eventRef(id);
      const snap = await t.get(ref);
      const existing = snap.exists ? snap.data() : null;
      if (d.id && !existing) throw new HttpsError("not-found", "Unknown event.");
      if (existing && existing.hostId !== uid) throw new HttpsError("not-found", "Unknown event.");
      if (existing && existing.status === "cancelled") throw new HttpsError("failed-precondition", "This event is cancelled.");
      const e = cleanEvent(d, existing);
      const base = {
        ...e,
        startsAt: Timestamp.fromDate(e.startsAt),
        hostRole: host.role,
        hostName: host.name,
        hostPhotoURL: host.photoURL,
        updatedAt: FieldValue.serverTimestamp(),
      };
      if (existing) {
        t.update(ref, base);
      } else {
        t.create(ref, { ...base, id, hostId: uid, sold: {}, held: {}, createdAt: FieldValue.serverTimestamp() });
      }
    });
    return { id };
  });

  /** Deletes an event nobody has bought tickets to. Events with sales are cancelled instead. */
  const eventsDelete = onCall(callable, async (req) => {
    const uid = requireUser(req);
    await limitBoth(req, uid, "eventsDelete", 60, 120);
    const snap = await hostEvent(uid, req.data && req.data.id);
    const e = snap.data();
    const gone = Object.values(e.sold || {}).concat(Object.values(e.held || {})).reduce((a, b) => a + b, 0);
    if (gone > 0) throw new HttpsError("failed-precondition", "Tickets have been sold, so it can't be deleted. Cancel it instead.");
    const orders = await db.collection("ticketOrders").where("eventId", "==", snap.id).limit(1).get();
    if (!orders.empty) throw new HttpsError("failed-precondition", "Tickets have been sold, so it can't be deleted. Cancel it instead.");
    await snap.ref.delete();
    return { deleted: true };
  });

  /** When an account is deleted: its unsold events go, and the ones with sales are cancelled. */
  const eventsDeleteAll = onCall(callable, async (req) => {
    const uid = requireUser(req);
    await limitBoth(req, uid, "eventsDeleteAll", 10, 30);
    const list = await db.collection("events").where("hostId", "==", uid).limit(500).get();
    let deleted = 0, cancelled = 0;
    for (const doc of list.docs) {
      const orders = await db.collection("ticketOrders").where("eventId", "==", doc.id).limit(1).get();
      if (orders.empty) {
        await doc.ref.delete();
        deleted++;
      } else if (doc.get("status") !== "cancelled") {
        await doc.ref.update({ status: "cancelled", updatedAt: FieldValue.serverTimestamp() });
        cancelled++;
      }
    }
    return { deleted, cancelled };
  });

  /** Scans a ticket at the door (or undoes a scan). Only the event's host can. */
  const ticketsCheckIn = onCall(callable, async (req) => {
    const uid = requireUser(req);
    const d = req.data || {};
    if (!isSecret(d.code)) return { result: "unknown" };
    // Generous: a big show's door can scan a few thousand tickets in an hour.
    await limitBoth(req, uid, "ticketsCheckIn", 5000, 10000);
    const event = await hostEvent(uid, d.eventId);
    const ref = event.ref.collection("tickets").doc(d.code);
    return db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) return { result: "unknown" };
      const k = snap.data();
      const about = { tierName: k.tierName, holderName: k.holderName, n: k.n, of: k.of };
      if (k.status === "void") return { result: "void", ...about };
      if (d.undo === true) {
        if (k.status === "used") t.update(ref, { status: "valid", usedAt: null });
        return { result: "undone", ...about };
      }
      if (k.status === "used") return { result: "used", usedAt: k.usedAt ? k.usedAt.toMillis() : 0, ...about };
      t.update(ref, { status: "used", usedAt: FieldValue.serverTimestamp() });
      return { result: "ok", ...about };
    });
  });

  // MARK: Orders

  /** Gives held tickets back (checkout expired, failed or was abandoned). */
  async function release(orderId, status) {
    await db.runTransaction(async (t) => {
      const oref = orderRef(orderId);
      const o = await t.get(oref);
      if (!o.exists || o.get("status") !== "pending") return;
      const eref = eventRef(o.get("eventId"));
      const e = await t.get(eref);
      if (e.exists) t.update(eref, shift(e.data(), o.get("lines"), "held", null));
      t.update(oref, { status, updatedAt: FieldValue.serverTimestamp() });
    });
  }

  /** A website order's Checkout session was paid. */
  async function fulfill(session) {
    const orderId = session.client_reference_id || (session.metadata && session.metadata.orderId);
    const details = session.customer_details || {};
    await fulfillOrder(orderId, {
      email: details.email,
      holder: details.name,
      paymentIntent: typeof session.payment_intent === "string" ? session.payment_intent : "",
    });
  }

  /**
   * The payment went through (website or app): turn the held tickets into real ones. Safe to call
   * twice. `paid` fills in what the order doesn't already have (the website's buyer email).
   */
  async function fulfillOrder(orderId, paid = {}) {
    if (!isSecret(orderId)) return;
    let done = null;
    await db.runTransaction(async (t) => {
      const oref = orderRef(orderId);
      const o = await t.get(oref);
      if (!o.exists) return;
      const order = o.data();
      if (order.status === "paid" || order.status === "refunded" || order.status === "disputed") return;
      const eref = eventRef(order.eventId);
      const e = await t.get(eref);
      const event = e.exists ? e.data() : null;

      // Pending: the tickets were held. Expired (Stripe's message came late, or the hold was given
      // back early): they're taken again now, even past capacity, because the buyer has paid.
      const from = order.status === "pending" ? "held" : null;
      if (event) t.update(eref, shift(event, order.lines, from, "sold"));

      const codes = [];
      const holder = order.name || paid.holder || "";
      for (const l of order.lines) {
        for (let i = 0; i < l.qty; i++) {
          const code = newSecret();
          codes.push(code);
          t.create(eref.collection("tickets").doc(code), {
            id: code,
            eventId: order.eventId,
            orderId,
            tierId: l.tierId,
            tierName: l.name,
            holderName: holder,
            n: codes.length,
            of: order.count,
            status: "valid",
            usedAt: null,
            createdAt: FieldValue.serverTimestamp(),
          });
        }
      }
      const email = String(paid.email || order.email || "").slice(0, 300);
      t.update(oref, {
        status: "paid",
        email,
        paymentIntent: paid.paymentIntent || order.paymentIntent || "",
        ticketIds: codes,
        paidAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      done = { ...order, email, event };
    });
    if (!done) return;

    const e = done.event || {};
    const when = e.startsAt ? eventTime(e) : "";
    const where = e.place ? e.place.name : "";
    const link = `${SITE}/t/${orderId}`;
    const inApp = Boolean(done.buyerId);
    if (done.email) {
      const what = done.lines.map((l) => `${l.qty} × ${l.name}`).join(", ");
      const title = e.title || "the event";
      await db.collection("mail").add({
        to: done.email,
        message: {
          subject: `Your tickets: ${e.title || "Artist Sphere event"}`,
          text: `Thanks${done.name ? `, ${done.name}` : ""}! You have ${what} for ${title}`
            + `${where ? ` at ${where}` : ""}${when ? `, ${when}` : ""}.\n\n`
            + (inApp ? "Your tickets are in the Artist Sphere app: Pay → Your tickets. They're also here:\n" : "Your tickets (show the QR codes at the door):\n")
            + `${link}\n\nKeep this email: anyone with the link can open your tickets.`,
          html: `<p>Thanks${done.name ? `, ${escapeHtml(done.name)}` : ""}! You have ${escapeHtml(what)} for <b>${escapeHtml(title)}</b>`
            + `${where ? ` at ${escapeHtml(where)}` : ""}${when ? `, ${escapeHtml(when)}` : ""}.</p>`
            + (inApp ? "<p>Your tickets are in the Artist Sphere app: <b>Pay → Your tickets</b>. Show the QR codes at the door.</p>"
              + `<p>They're also here: <a href="${link}">open your tickets</a>.</p>`
              : `<p><a href="${link}">Open your tickets</a> and show the QR codes at the door.</p>`)
            + "<p>Keep this email: anyone with the link can open your tickets.</p>",
        },
        createdAt: FieldValue.serverTimestamp(),
      }).catch((err) => logger.warn("ticket email not queued", { orderId, e: err.message }));
    }
    if (done.hostId) {
      await push(done.hostId, null, "Tickets sold",
        `${done.name || "Someone"} bought ${plural(done.count, "ticket", "tickets")} to ${e.title || "your event"}`,
        { type: "tickets", eventId: done.eventId },
      ).catch((err) => logger.warn("ticket push failed", { orderId, e: err.message }));
    }
  }

  /** A refund or dispute: the tickets stop working and go back on sale. */
  async function revoke(paymentIntent, status) {
    if (typeof paymentIntent !== "string" || !paymentIntent) return;
    const q = await db.collection("ticketOrders").where("paymentIntent", "==", paymentIntent).limit(1).get();
    if (q.empty) return;
    const oref = q.docs[0].ref;
    await db.runTransaction(async (t) => {
      const o = await t.get(oref);
      if (!o.exists || o.get("status") !== "paid") return;
      const order = o.data();
      const eref = eventRef(order.eventId);
      const e = await t.get(eref);
      if (e.exists) t.update(eref, shift(e.data(), order.lines, "sold", null));
      for (const code of order.ticketIds || []) t.update(eref.collection("tickets").doc(code), { status: "void" });
      t.update(oref, { status, updatedAt: FieldValue.serverTimestamp() });
    });
  }

  /** Orders whose checkout should have ended by now: ask Stripe what happened, in case its message was lost. */
  async function settleStale(eventId) {
    const cutoff = Timestamp.fromMillis(Date.now() - 5 * 60 * 1000);
    const stale = await db.collection("ticketOrders")
      .where("eventId", "==", eventId).where("status", "==", "pending").where("expiresAt", "<", cutoff)
      .limit(10).get();
    for (const doc of stale.docs) {
      const sid = doc.get("sessionId");
      try {
        if (doc.get("buyerId")) {
          // An app order: its hold is over, so stop the payment (unless it went through).
          await settleAppOrder(doc.id, doc.get("paymentIntent"), true);
          continue;
        }
        const s = sid ? await stripe().checkout.sessions.retrieve(sid) : null;
        if (s && s.status === "complete" && s.payment_status === "paid") await fulfill(s);
        else if (!s || s.status === "expired") await release(doc.id, "expired");
      } catch (e) {
        logger.warn("stale order check failed", { order: doc.id, e: e.message });
      }
    }
  }

  /**
   * Asks Stripe about an app order's payment. Paid: the tickets are made. Not paid and `stop`
   * (the buyer closed the sheet, or the hold ran out): the payment is cancelled so it can't go
   * through later, and the tickets go back on sale. Returns the order's status afterwards.
   */
  async function settleAppOrder(orderId, piId, stop) {
    let pi = piId ? await stripe().paymentIntents.retrieve(piId) : null;
    if (pi && pi.status === "succeeded") {
      await fulfillOrder(orderId, { paymentIntent: pi.id });
    } else if (stop) {
      if (pi && UNPAID.includes(pi.status)) {
        try {
          pi = await stripe().paymentIntents.cancel(pi.id);
        } catch (e) {
          // It was paid in the meantime: look again.
          pi = await stripe().paymentIntents.retrieve(pi.id);
          if (pi.status === "succeeded") await fulfillOrder(orderId, { paymentIntent: pi.id });
        }
      }
      if (!pi || pi.status === "canceled") await release(orderId, "expired");
    }
    const after = await orderRef(orderId).get();
    return after.exists ? after.get("status") : "expired";
  }

  /** Stripe events, from stripeWebhook in payments.js. */
  async function onTicketEvent(event) {
    const o = event.data.object;
    const ours = (s) => s && s.metadata && s.metadata.kind === "tickets";
    // Bought in the app (a plain PaymentIntent). Website orders' PaymentIntents are handled
    // through their Checkout session events instead, which carry the buyer's email.
    const fromApp = ours(o) && o.metadata.source === "app" && isSecret(o.metadata.orderId);
    switch (event.type) {
      case "payment_intent.succeeded":
        if (fromApp) await fulfillOrder(o.metadata.orderId, { paymentIntent: o.id });
        break;
      case "payment_intent.canceled":
        if (fromApp) await release(o.metadata.orderId, "expired");
        break;
      case "checkout.session.completed":
        if (ours(o) && o.payment_status === "paid") await fulfill(o);
        break;
      case "checkout.session.async_payment_succeeded":
        if (ours(o)) await fulfill(o);
        break;
      case "checkout.session.expired":
      case "checkout.session.async_payment_failed":
        if (ours(o) && isSecret(o.client_reference_id)) await release(o.client_reference_id, event.type.endsWith("expired") ? "expired" : "failed");
        break;
      case "charge.refunded":
        // Only a full refund voids the tickets.
        if (o.refunded) await revoke(o.payment_intent, "refunded");
        break;
      case "charge.dispute.created":
        await revoke(o.payment_intent, "disputed");
        break;
      default:
        break;
    }
  }

  /**
   * Holds the tickets for a new pending order (website or app). `buyerId` and `email` are set for
   * app orders. Throws a message for the buyer if they can't be had.
   */
  async function holdOrder({ eventId, hostId, items, name, buyerId = "", email = "" }) {
    const orderId = newSecret();
    const expiresAt = Date.now() + HOLD_MINUTES * 60 * 1000 + 60 * 1000;
    let order, event;
    await db.runTransaction(async (t) => {
      const eref = eventRef(eventId);
      const snap = await t.get(eref);
      if (!snap.exists) throw new HttpsError("not-found", "This event doesn't exist.");
      event = snap.data();
      if (event.status === "cancelled") throw new HttpsError("failed-precondition", "This event was cancelled.");
      if (event.status !== "onSale") throw new HttpsError("failed-precondition", "Tickets aren't on sale right now.");
      if (event.startsAt.toMillis() < Date.now()) throw new HttpsError("failed-precondition", "This event has already happened.");
      order = priceOrder(event, items);
      t.update(eref, shift(event, order.lines, null, "held"));
      t.create(orderRef(orderId), {
        id: orderId,
        eventId,
        hostId,
        eventTitle: event.title,
        name,
        email: String(email || "").slice(0, 300),
        // The app user who bought it; empty for website orders.
        buyerId,
        lines: order.lines,
        count: order.count,
        subtotal: order.subtotal,
        fee: order.fee,
        // Artist Sphere's cut, part of `fee`.
        platform: order.platform,
        total: order.total,
        status: "pending",
        sessionId: "",
        paymentIntent: "",
        expiresAt: Timestamp.fromMillis(expiresAt),
        createdAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
    });
    return { orderId, order, event, expiresAt };
  }

  /** What the app shows for one of the buyer's orders, with each ticket's QR code text. */
  async function appOrder(id, o) {
    const esnap = await eventRef(o.eventId).get();
    const e = esnap.exists ? esnap.data() : null;
    let tickets = [];
    if (o.status !== "pending" && (o.ticketIds || []).length) {
      const docs = await Promise.all(o.ticketIds.map((c) => eventRef(o.eventId).collection("tickets").doc(c).get()));
      tickets = docs.filter((x) => x.exists).map((x) => {
        const k = x.data();
        return { id: k.id, tierName: k.tierName, holderName: k.holderName, n: k.n, of: k.of, status: k.status, qr: qrText(o.eventId, k.id) };
      });
    }
    return {
      id,
      status: o.status,
      name: o.name,
      lines: o.lines.map((l) => ({ tierId: l.tierId, name: l.name, qty: l.qty, price: l.price })),
      count: o.count,
      subtotal: o.subtotal,
      fee: o.fee,
      total: o.total,
      event: e ? { ...publicEvent(o.eventId, e), hostId: e.hostId || "" } : null,
      tickets,
    };
  }

  // MARK: Buying in the app

  /**
   * Holds the tickets and starts the payment; the app finishes it in Stripe's payment sheet (card
   * or Apple Pay) and then calls ticketsConfirm.
   */
  const ticketsBuy = onCall(callable, async (req) => {
    const uid = requireUser(req);
    const d = req.data || {};
    if (!isId(d.eventId)) throw new HttpsError("not-found", "This event doesn't exist.");
    // Like the website: 10 checkouts an hour, plus the event's shared cap.
    await limitBoth(req, uid, "ticketsBuy", 10, 30);
    await limit(`ticketsCheckout_event_${d.eventId}`, 600, hour);

    const first = await eventRef(d.eventId).get();
    if (!first.exists) throw new HttpsError("not-found", "This event doesn't exist.");
    const hostId = first.get("hostId");
    if (hostId === uid) throw new HttpsError("failed-precondition", "This is your own event.");
    const [me, host] = await Promise.all([db.doc(`users/${uid}`).get(), db.doc(`users/${hostId}`).get()]);
    if ((host.get("blocked") || []).includes(uid) || (me.get("blocked") || []).includes(hostId)) {
      throw new HttpsError("permission-denied", "You can't buy tickets to this event.");
    }
    // No name typed: the one on their profile.
    let name = text(d.name, BUYER_NAME_LENGTH);
    if (!name) name = (await profile(uid).catch(() => ({ name: "" }))).name.slice(0, BUYER_NAME_LENGTH);
    if (!name) throw bad("Type the name for the guest list.");

    // Give back this buyer's own unfinished holds (an earlier sheet they left), and anyone's stale ones.
    const mine = await db.collection("ticketOrders").where("buyerId", "==", uid).where("status", "==", "pending").limit(5).get();
    for (const doc of mine.docs) {
      await settleAppOrder(doc.id, doc.get("paymentIntent"), true).catch((e) => logger.warn("old hold not settled", { id: doc.id, e: e.message }));
    }
    await settleStale(d.eventId).catch((e) => logger.warn("settleStale failed", { eventId: d.eventId, e: e.message }));

    const payout = await db.doc(`payouts/${hostId}`).get();
    const destination = payout.exists ? payout.get("accountId") : "";
    const acct = destination ? await stripe().accounts.retrieve(destination) : null;
    if (!isReady(acct)) throw new HttpsError("failed-precondition", "Tickets aren't on sale right now. Try again later.");

    const email = req.auth.token.email || "";
    const { orderId, order, event } = await holdOrder({ eventId: d.eventId, hostId, items: d.items, name, buyerId: uid, email });

    let pi;
    try {
      pi = await stripe().paymentIntents.create({
        amount: order.total,
        currency: "usd",
        // Cards and Apple Pay. No delayed methods, so a ticket is paid or it isn't.
        payment_method_types: ["card"],
        application_fee_amount: order.fee,
        transfer_data: { destination },
        description: `Artist Sphere tickets: ${event.title}`.slice(0, 250),
        receipt_email: email || undefined,
        metadata: { kind: "tickets", source: "app", orderId, eventId: d.eventId, buyerId: uid },
      }, { idempotencyKey: `artistsphere-tickets-${orderId}` });
    } catch (e) {
      logger.error("ticket payment failed to start", { orderId, e: e.message });
      await release(orderId, "failed");
      throw new HttpsError("unavailable", "Couldn't start the payment. Try again in a minute.");
    }
    await orderRef(orderId).update({ paymentIntent: pi.id });
    return {
      orderId,
      clientSecret: pi.client_secret,
      publishableKey: STRIPE_PUBLISHABLE_KEY.value(),
      subtotal: order.subtotal,
      fee: order.fee,
      total: order.total,
    };
  });

  /**
   * The payment sheet closed. Paid: makes the tickets now (not waiting for the webhook) and returns
   * the order. `cancel` (the buyer backed out): stops the payment and gives the tickets back.
   */
  const ticketsConfirm = onCall(callable, async (req) => {
    const uid = requireUser(req);
    const d = req.data || {};
    if (!isSecret(d.orderId)) throw new HttpsError("not-found", "Unknown order.");
    await limitBoth(req, uid, "ticketsConfirm", 60, 200);
    const snap = await orderRef(d.orderId).get();
    if (!snap.exists || snap.get("buyerId") !== uid) throw new HttpsError("not-found", "Unknown order.");
    if (snap.get("status") === "pending") {
      await settleAppOrder(d.orderId, snap.get("paymentIntent"), d.cancel === true);
    }
    const after = await orderRef(d.orderId).get();
    return appOrder(d.orderId, after.data());
  });

  /** The signed-in user's ticket orders from the app, newest first, with their tickets. */
  const ticketsMine = onCall(callable, async (req) => {
    const uid = requireUser(req);
    await limitBoth(req, uid, "ticketsMine", 300, 600);
    const q = await db.collection("ticketOrders").where("buyerId", "==", uid).limit(300).get();
    const orders = q.docs
      .filter((x) => ["paid", "refunded", "disputed"].includes(x.get("status")))
      .sort((a, b) => (b.get("createdAt") ? b.get("createdAt").toMillis() : 0) - (a.get("createdAt") ? a.get("createdAt").toMillis() : 0))
      .slice(0, 50);
    return { orders: await Promise.all(orders.map((x) => appOrder(x.id, x.data()))) };
  });

  // MARK: The website (artistsphere.app/e/<event> and /t/<order>)

  async function getEvent(req) {
    const id = req.query.id;
    if (!isId(id)) throw new HttpsError("not-found", "This event doesn't exist.");
    const snap = await eventRef(id).get();
    if (!snap.exists) throw new HttpsError("not-found", "This event doesn't exist.");
    return publicEvent(id, snap.data());
  }

  async function checkout(req, ip) {
    const d = req.body || {};
    if (!isId(d.eventId)) throw new HttpsError("not-found", "This event doesn't exist.");
    const name = text(d.name, BUYER_NAME_LENGTH);
    if (!name) throw bad("Type the name for the guest list.");
    await limit(`ticketsCheckout_ip_${ip}`, 10, hour);
    await limit(`ticketsCheckout_event_${d.eventId}`, 600, hour);

    // Best effort: never blocks a sale (e.g. while its index is still building after a deploy).
    await settleStale(d.eventId).catch((e) => logger.warn("settleStale failed", { eventId: d.eventId, e: e.message }));

    const first = await eventRef(d.eventId).get();
    if (!first.exists) throw new HttpsError("not-found", "This event doesn't exist.");
    const hostId = first.get("hostId");
    const payout = await db.doc(`payouts/${hostId}`).get();
    const destination = payout.exists ? payout.get("accountId") : "";
    const acct = destination ? await stripe().accounts.retrieve(destination) : null;
    if (!isReady(acct)) throw new HttpsError("failed-precondition", "Tickets aren't on sale right now. Try again later.");

    const { orderId, order, event, expiresAt } = await holdOrder({ eventId: d.eventId, hostId, items: d.items, name });

    const when = eventTime(event);
    let session;
    try {
      session = await stripe().checkout.sessions.create({
        mode: "payment",
        client_reference_id: orderId,
        // Cards, plus Apple Pay and Google Pay. No delayed methods, so a ticket is paid or it isn't.
        payment_method_types: ["card"],
        line_items: [
          ...order.lines.map((l) => ({
            quantity: l.qty,
            price_data: {
              currency: "usd",
              unit_amount: l.price,
              product_data: { name: `${event.title}: ${l.name}`.slice(0, 250), description: `${event.place.name}, ${when}`.slice(0, 250) },
            },
          })),
          {
            quantity: 1,
            price_data: { currency: "usd", unit_amount: order.fee, product_data: { name: "Service fee" } },
          },
        ],
        payment_intent_data: {
          application_fee_amount: order.fee,
          transfer_data: { destination },
          description: `Artist Sphere tickets: ${event.title}`.slice(0, 250),
          metadata: { kind: "tickets", orderId, eventId: d.eventId },
        },
        metadata: { kind: "tickets", orderId, eventId: d.eventId },
        expires_at: Math.floor(expiresAt / 1000),
        success_url: `${SITE}/t/${orderId}`,
        cancel_url: `${SITE}/e/${d.eventId}?back=${orderId}`,
      }, { idempotencyKey: `artistsphere-tickets-${orderId}` });
    } catch (e) {
      logger.error("checkout session failed", { orderId, e: e.message });
      await release(orderId, "failed");
      throw new HttpsError("unavailable", "Couldn't start checkout. Try again in a minute.");
    }
    await orderRef(orderId).update({ sessionId: session.id });
    return { url: session.url };
  }

  /** The buyer tapped Back on Stripe's page: end that checkout and give the tickets back now. */
  async function cancelCheckout(req, ip) {
    const id = (req.body || {}).order;
    if (!isSecret(id)) return { ok: true };
    await limit(`ticketsCancel_ip_${ip}`, 30, hour);
    const snap = await orderRef(id).get();
    if (!snap.exists || snap.get("status") !== "pending") return { ok: true };
    const sid = snap.get("sessionId");
    if (sid) {
      try {
        await stripe().checkout.sessions.expire(sid);
      } catch (e) {
        // Already paid or expired: leave it to the webhook.
        logger.info("session not expired", { id, e: e.message });
        return { ok: true };
      }
    }
    await release(id, "expired");
    return { ok: true };
  }

  async function getOrder(req, ip) {
    const id = req.query.id;
    if (!isSecret(id)) throw new HttpsError("not-found", "We couldn't find these tickets. Check the link in your email.");
    await limit(`ticketsOrder_ip_${ip}`, 300, hour);
    let snap = await orderRef(id).get();
    if (!snap.exists) throw new HttpsError("not-found", "We couldn't find these tickets. Check the link in your email.");

    // Back from Stripe before its webhook arrived: ask Stripe directly.
    if (snap.get("status") === "pending" && snap.get("sessionId")) {
      try {
        const s = await stripe().checkout.sessions.retrieve(snap.get("sessionId"));
        if (s.status === "complete" && s.payment_status === "paid") {
          await fulfill(s);
          snap = await orderRef(id).get();
        }
      } catch (e) {
        logger.warn("order check failed", { id, e: e.message });
      }
    }

    const o = snap.data();
    const e = (await eventRef(o.eventId).get()).data();
    const out = {
      status: o.status,
      name: o.name,
      lines: o.lines.map((l) => ({ name: l.name, qty: l.qty, price: l.price })),
      subtotal: o.subtotal,
      fee: o.fee,
      total: o.total,
      event: e ? publicEvent(o.eventId, e) : null,
      tickets: [],
    };
    if (o.status === "paid" && e) {
      const docs = await Promise.all((o.ticketIds || []).map((c) => eventRef(o.eventId).collection("tickets").doc(c).get()));
      out.tickets = await Promise.all(docs.filter((x) => x.exists).map(async (x) => {
        const k = x.data();
        return {
          tierName: k.tierName,
          n: k.n,
          of: k.of,
          status: k.status,
          short: k.id.slice(0, 8).toUpperCase(),
          qr: await QRCode.toString(qrText(o.eventId, k.id), { type: "svg", margin: 2, errorCorrectionLevel: "M", color: { dark: "#000000", light: "#ffffff" } }),
        };
      }));
    }
    return out;
  }

  const ticketsApi = onRequest(
    { secrets: [STRIPE_SECRET_KEY], cors: false, timeoutSeconds: 30, maxInstances: 10 },
    async (req, res) => {
      res.set("Cache-Control", "no-store");
      res.set("X-Content-Type-Options", "nosniff");
      const origin = req.get("origin");
      if (origin && !ALLOWED_ORIGINS.includes(origin)) {
        res.status(403).json({ error: "Not allowed." });
        return;
      }
      const ip = String(req.ip || "unknown");
      const route = req.path.replace(/^\/api\/tickets/, "").replace(/\/+$/, "");
      try {
        let out;
        if (req.method === "GET" && route === "/event") {
          await limit(`ticketsEvent_ip_${ip}`, 600, hour);
          out = await getEvent(req);
        } else if (req.method === "GET" && route === "/order") {
          out = await getOrder(req, ip);
        } else if (req.method === "POST" && (route === "/checkout" || route === "/cancel")) {
          if (!req.is("application/json")) throw bad("Send JSON.");
          out = route === "/checkout" ? await checkout(req, ip) : await cancelCheckout(req, ip);
        } else {
          res.status(404).json({ error: "Not found." });
          return;
        }
        res.json(out);
      } catch (e) {
        if (e instanceof HttpsError) {
          res.status(e.httpErrorCode.status).json({ error: e.message });
        } else {
          logger.error("ticketsApi failed", { route, e: e.message });
          res.status(500).json({ error: "Something went wrong. Try again." });
        }
      }
    },
  );

  return {
    functions: { eventsSave, eventsDelete, eventsDeleteAll, ticketsCheckIn, ticketsBuy, ticketsConfirm, ticketsMine, ticketsApi },
    onTicketEvent,
  };
};

Object.assign(module.exports, { cleanEvent, priceOrder, available, shift, publicEvent, qrText, MAX_PER_ORDER });
