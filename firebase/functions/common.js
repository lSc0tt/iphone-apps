// Shared by payments.js (artists and venues paying each other) and tickets.js (selling tickets):
// the Stripe keys and client, the fee math and the rate limiter.

const Stripe = require("stripe");
const { HttpsError } = require("firebase-functions/v2/https");
const { defineSecret, defineString } = require("firebase-functions/params");

const STRIPE_SECRET_KEY = defineSecret("STRIPE_SECRET_KEY");
const STRIPE_WEBHOOK_SECRET = defineSecret("STRIPE_WEBHOOK_SECRET");
const STRIPE_PUBLISHABLE_KEY = defineString("STRIPE_PUBLISHABLE_KEY", {
  description: "Stripe publishable key (pk_live_... or pk_test_...). Not a secret.",
});

// Same numbers as PayMath in GigBook/Logic/Payments.swift.
const CARD_PERMILLE = 29; // 2.9%
const CARD_FIXED_CENTS = 30;
// Artist Sphere's own cut, paid by the payer on top of Stripe's card fee. Change these here and
// in PayMath (GigBook/Logic/Payments.swift) together.
// Stripe's ACH Direct Debit (bank payment) rate: 0.8%, at most $5.
const BANK_PERMILLE = 8;
const BANK_CAP_CENTS = 500;
// Pay (artists and venues paying each other): 2.9% of the amount, at most $75 a payment, so big
// bookings stay in the app instead of going to a bank transfer. Over $15,000 (bank payments only)
// the cap becomes 0.5%, so the cut always stays above Stripe's payout fee (0.25% + 25¢).
const PLATFORM_PERMILLE = 29;
const PLATFORM_CAP_CENTS = 7500;
const PLATFORM_FLOOR_PERMILLE = 5;
// Tickets: 5% of the ticket prices plus 99¢ a ticket.
const TICKET_PERMILLE = 50;
const TICKET_FIXED_CENTS = 99;
const MIN_CENTS = 100;
// Largest single payment: by card, and by bank (cheaper for big bookings, and less fraud risk).
const MAX_CENTS = 1000000; // $10,000
const BANK_MAX_CENTS = 5000000; // $50,000

/**
 * The smallest card charge that still leaves `amount` for the recipient and `platform` for Artist
 * Sphere after Stripe's card fee. `fee` (card fee + platform) is what Artist Sphere's Stripe account keeps.
 */
function charge(amount, platform) {
  const net = amount + platform + CARD_FIXED_CENTS;
  const total = Math.floor((net * 1000 + (1000 - CARD_PERMILLE) - 1) / (1000 - CARD_PERMILLE));
  return { amount, platform, fee: total - amount, total };
}

/** The same, for a bank payment: Stripe takes 0.8% of the total, at most $5. */
function bankCharge(amount, platform) {
  const net = amount + platform;
  let total = Math.floor((net * 1000 + (1000 - BANK_PERMILLE) - 1) / (1000 - BANK_PERMILLE));
  if (total - net > BANK_CAP_CENTS) total = net + BANK_CAP_CENTS;
  return { amount, platform, fee: total - amount, total };
}

/** Artist Sphere's cut of a Pay payment. */
function platformCut(amount) {
  const cap = Math.max(PLATFORM_CAP_CENTS, Math.floor((amount * PLATFORM_FLOOR_PERMILLE + 500) / 1000));
  return Math.min(cap, Math.floor((amount * PLATFORM_PERMILLE + 500) / 1000));
}

/** A payment through the Pay tab by card (or Apple Pay). */
function quote(amount) {
  return charge(amount, platformCut(amount));
}

/** A payment through the Pay tab from a bank account. */
function bankQuote(amount) {
  return bankCharge(amount, platformCut(amount));
}

/** A ticket order: `subtotal` is the ticket prices added up, `count` the number of tickets. */
function ticketQuote(subtotal, count) {
  return charge(subtotal, Math.floor((subtotal * TICKET_PERMILLE + 500) / 1000) + TICKET_FIXED_CENTS * count);
}

const usd = (cents) => `$${(cents / 100).toFixed(2)}`;

// The web app (artistsphere.app/app) calls the callables from the browser, so they allow these
// origins and no others. The phone apps don't send an Origin, so CORS doesn't affect them. App Check
// (reCAPTCHA Enterprise on the web) still proves each call comes from the real site; localhost is
// for `npm run dev`, which needs an App Check debug token.
const WEB_ORIGINS = [
  "https://artistsphere.app",
  "https://artistsphere.web.app",
  "https://giga-451c3.web.app",
  "http://localhost:5173",
];

let stripeClient;
function stripe() {
  if (!stripeClient) stripeClient = new Stripe(STRIPE_SECRET_KEY.value(), { maxNetworkRetries: 2 });
  return stripeClient;
}

function projectId() {
  return process.env.GCLOUD_PROJECT || JSON.parse(process.env.FIREBASE_CONFIG || "{}").projectId;
}

const isReady = (acct) =>
  Boolean(acct && acct.payouts_enabled && acct.capabilities && acct.capabilities.transfers === "active");

/** Rate limits kept in limits/ (no app access; a TTL policy on expiresAt clears old ones). */
function limiter(db) {
  /** At most `max` calls per `windowMs` for this key. */
  async function limit(key, max, windowMs) {
    const ref = db.doc(`limits/${String(key).replace(/[\/.]/g, "_").slice(0, 200)}`);
    await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      const now = Date.now();
      const hits = (snap.get("hits") || []).filter((x) => x > now - windowMs);
      if (hits.length >= max) {
        throw new HttpsError("resource-exhausted", "Too many tries in a short time. Wait a few minutes and try again.");
      }
      hits.push(now);
      t.set(ref, { hits, expiresAt: new Date(now + windowMs) });
    });
  }

  /** Per user and per IP, over an hour. For callables (req.auth, req.rawRequest). */
  async function limitBoth(req, uid, name, perUser, perIp) {
    const hour = 3600 * 1000;
    await limit(`${name}_${uid}`, perUser, hour);
    const ip = req.rawRequest && req.rawRequest.ip;
    if (ip) await limit(`${name}_ip_${ip}`, perIp, hour);
  }

  return { limit, limitBoth };
}

/** The signed-in user, or an error. */
function requireUser(req) {
  if (!req.auth || !req.auth.uid) throw new HttpsError("unauthenticated", "Sign in first.");
  return req.auth.uid;
}

module.exports = {
  STRIPE_SECRET_KEY,
  STRIPE_WEBHOOK_SECRET,
  STRIPE_PUBLISHABLE_KEY,
  MIN_CENTS,
  MAX_CENTS,
  BANK_MAX_CENTS,
  quote,
  bankQuote,
  ticketQuote,
  usd,
  WEB_ORIGINS,
  stripe,
  projectId,
  isReady,
  limiter,
  requireUser,
};
