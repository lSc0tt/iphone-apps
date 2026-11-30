// Artist Sphere payments: artists and venues pay each other through Stripe Connect.
//
// Each user who wants to get paid has a Stripe Express account (payouts/{uid}). A payment is a
// Stripe "destination charge": the payer's card is charged on Artist Sphere's Stripe account, `amount` goes
// to the recipient's account, and the rest (`fee`) stays with Artist Sphere to cover Stripe's card fee.
// Stripe pays the recipient out to their bank on its normal schedule.
//
// The Stripe secret key never leaves this server. It's in Secret Manager:
//   firebase functions:secrets:set STRIPE_SECRET_KEY        (sk_live_... or sk_test_...)
//   firebase functions:secrets:set STRIPE_WEBHOOK_SECRET    (whsec_... from the webhook below)
// The publishable key (pk_...) isn't secret; `firebase deploy` asks for it once and keeps it in
// functions/.env.<project>. The app gets it from paymentsCreate, so no key is built into the app.
//
// Webhook: Stripe dashboard → Developers → Webhooks → Add endpoint (an "Your account" endpoint,
// not a Connect one) at https://us-central1-<project>.cloudfunctions.net/stripeWebhook, with the
// events payment_intent.succeeded, payment_intent.payment_failed, payment_intent.canceled,
// payment_intent.processing, charge.refunded and charge.dispute.created.
//
// Every callable requires a signed-in user and a valid App Check token, checks its input, and is
// rate-limited per user and per IP. The fee math must match PayMath in GigBook/Logic/Payments.swift.

const Stripe = require("stripe");
const { FieldValue } = require("firebase-admin/firestore");
const { logger } = require("firebase-functions/v2");
const { onCall, onRequest, HttpsError } = require("firebase-functions/v2/https");
const { defineSecret, defineString } = require("firebase-functions/params");

const STRIPE_SECRET_KEY = defineSecret("STRIPE_SECRET_KEY");
const STRIPE_WEBHOOK_SECRET = defineSecret("STRIPE_WEBHOOK_SECRET");
const STRIPE_PUBLISHABLE_KEY = defineString("STRIPE_PUBLISHABLE_KEY", {
  description: "Stripe publishable key (pk_live_... or pk_test_...). Not a secret.",
});

// Same numbers as PayMath in GigBook/Logic/Payments.swift.
const CARD_PERMILLE = 29; // 2.9%
const CARD_FIXED_CENTS = 30;
const PLATFORM_PERCENT = 0;
const MIN_CENTS = 100;
const MAX_CENTS = 1000000;
const NOTE_LENGTH = 200;

function quote(amount) {
  const platform = Math.floor((amount * PLATFORM_PERCENT + 50) / 100);
  const net = amount + platform + CARD_FIXED_CENTS;
  const total = Math.floor((net * 1000 + (1000 - CARD_PERMILLE) - 1) / (1000 - CARD_PERMILLE));
  return { amount, fee: total - amount, total };
}

const usd = (cents) => `$${(cents / 100).toFixed(2)}`;

let stripeClient;
function stripe() {
  if (!stripeClient) stripeClient = new Stripe(STRIPE_SECRET_KEY.value(), { maxNetworkRetries: 2 });
  return stripeClient;
}

function projectId() {
  return process.env.GCLOUD_PROJECT || JSON.parse(process.env.FIREBASE_CONFIG || "{}").projectId;
}

// Only the iPhone app calls these (no browser), so CORS is off; App Check proves it's the real app.
const callable = { enforceAppCheck: true, cors: false, secrets: [STRIPE_SECRET_KEY], timeoutSeconds: 30 };

module.exports = ({ db, push }) => {
  /** The signed-in user, or an error. */
  function requireUser(req) {
    if (!req.auth || !req.auth.uid) throw new HttpsError("unauthenticated", "Sign in first.");
    return req.auth.uid;
  }

  /** At most `max` calls per `windowMs` for this key. Kept in limits/ (no app access). */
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

  async function limitBoth(req, uid, name, perUser, perIp) {
    const hour = 3600 * 1000;
    await limit(`${name}_${uid}`, perUser, hour);
    const ip = req.rawRequest && req.rawRequest.ip;
    if (ip) await limit(`${name}_ip_${ip}`, perIp, hour);
  }

  async function userDoc(uid) {
    const snap = await db.doc(`users/${uid}`).get();
    return snap.exists ? snap.data() : null;
  }

  /** The name on their artist or venue profile. */
  async function profileName(uid, role) {
    const snap = await db.doc(`${role === "artist" ? "artists" : "venues"}/${uid}`).get();
    return String((snap.exists && snap.get("name")) || "").slice(0, 80);
  }

  const isReady = (acct) =>
    Boolean(acct && acct.payouts_enabled && acct.capabilities && acct.capabilities.transfers === "active");

  /** Copies the Stripe account's state into payouts/{uid}. */
  async function saveAccount(uid, acct) {
    const state = { accountId: acct.id, ready: isReady(acct), detailsSubmitted: Boolean(acct.details_submitted) };
    await db.doc(`payouts/${uid}`).set({ ...state, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    return state;
  }

  const status = (pi) => {
    switch (pi.status) {
      case "succeeded":
        return "succeeded";
      case "canceled":
        return "canceled";
      case "requires_payment_method":
        return pi.last_payment_error ? "failed" : "pending";
      default:
        return "pending";
    }
  };

  /** Records a PaymentIntent's state on payments/{id}; tells the recipient the first time it succeeds. */
  async function syncIntent(pi, override) {
    const ref = db.doc(`payments/${pi.id}`);
    const next = override || status(pi);
    let newlyPaid = null;
    await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) return; // Not one of ours.
      const before = snap.get("status");
      // Once paid, only a refund or dispute changes it; a late "processing" event mustn't undo it.
      if (before === next) return;
      if (["succeeded", "refunded", "disputed"].includes(before) && !["refunded", "disputed"].includes(next)) return;
      t.update(ref, { status: next, updatedAt: FieldValue.serverTimestamp() });
      if (next === "succeeded") newlyPaid = snap.data();
    });
    if (newlyPaid) {
      const p = newlyPaid;
      await push(p.to, p.from, "Payment received", `${p.fromName || "Someone"} paid you ${usd(p.amount)}`, {
        type: "payment",
        paymentId: pi.id,
      }).catch((e) => logger.warn("payment push failed", { id: pi.id, e: e.message }));
    }
    return next;
  }

  // MARK: Getting paid

  /** Makes (or reuses) the user's Stripe account and returns Stripe's sign-up link. */
  const payoutsSetup = onCall(callable, async (req) => {
    const uid = requireUser(req);
    await limitBoth(req, uid, "payoutsSetup", 10, 30);
    const user = await userDoc(uid);
    if (!user) throw new HttpsError("failed-precondition", "Finish setting up your Artist Sphere account first.");

    const existing = await db.doc(`payouts/${uid}`).get();
    let accountId = existing.exists ? existing.get("accountId") : "";
    if (!accountId) {
      const name = await profileName(uid, user.role);
      const acct = await stripe().accounts.create(
        {
          type: "express",
          country: "US",
          email: req.auth.token.email || undefined,
          capabilities: { transfers: { requested: true } },
          business_profile: {
            // 7929: bands, orchestras and other entertainers. Venues can change it in Stripe's form.
            mcc: user.role === "artist" ? "7929" : undefined,
            name: name || undefined,
            product_description: user.role === "artist" ? "Live music performances booked on Artist Sphere" : "Music venue paying and booking artists on Artist Sphere",
          },
          metadata: { uid, role: user.role },
        },
        // Two quick taps make one account, not two.
        { idempotencyKey: `artistsphere-account-${uid}` },
      );
      accountId = acct.id;
      await saveAccount(uid, acct);
    }

    const base = `https://us-central1-${projectId()}.cloudfunctions.net/stripeReturn`;
    const link = await stripe().accountLinks.create({
      account: accountId,
      type: "account_onboarding",
      refresh_url: `${base}?to=refresh`,
      return_url: `${base}?to=done`,
    });
    return { url: link.url };
  });

  /** Re-reads the user's Stripe account (after the sign-up form, or when the Pay tab opens). */
  const payoutsStatus = onCall(callable, async (req) => {
    const uid = requireUser(req);
    await limitBoth(req, uid, "payoutsStatus", 60, 200);
    const snap = await db.doc(`payouts/${uid}`).get();
    if (!snap.exists || !snap.get("accountId")) return { accountId: "", ready: false, detailsSubmitted: false };
    return saveAccount(uid, await stripe().accounts.retrieve(snap.get("accountId")));
  });

  /** A one-time link to the user's Stripe Express dashboard: balance, payouts, bank, tax forms. */
  const payoutsDashboard = onCall(callable, async (req) => {
    const uid = requireUser(req);
    await limitBoth(req, uid, "payoutsDashboard", 20, 60);
    const snap = await db.doc(`payouts/${uid}`).get();
    if (!snap.exists || !snap.get("detailsSubmitted")) {
      throw new HttpsError("failed-precondition", "Finish setting up payouts first.");
    }
    const link = await stripe().accounts.createLoginLink(snap.get("accountId"));
    return { url: link.url };
  });

  // MARK: Paying someone

  /** Starts a payment from the signed-in user to `to`; the app finishes it in Stripe's payment sheet. */
  const paymentsCreate = onCall(callable, async (req) => {
    const uid = requireUser(req);
    const d = req.data || {};
    const to = d.to;
    const amount = d.amount;
    const note = typeof d.note === "string" ? d.note.trim().slice(0, NOTE_LENGTH) : "";
    const bookingId = typeof d.bookingId === "string" ? d.bookingId : "";

    if (typeof to !== "string" || !to || to.length > 128 || to.includes("/")) {
      throw new HttpsError("invalid-argument", "Pick who to pay.");
    }
    if (to === uid) throw new HttpsError("invalid-argument", "You can't pay yourself.");
    if (!Number.isInteger(amount) || amount < MIN_CENTS || amount > MAX_CENTS) {
      throw new HttpsError("invalid-argument", `Payments are ${usd(MIN_CENTS)} to ${usd(MAX_CENTS)}.`);
    }
    if (bookingId.length > 128 || bookingId.includes("/")) throw new HttpsError("invalid-argument", "Unknown booking.");
    if (d.note !== undefined && typeof d.note !== "string") throw new HttpsError("invalid-argument", "The note must be text.");

    await limitBoth(req, uid, "paymentsCreate", 20, 60);

    const [me, them] = await Promise.all([userDoc(uid), userDoc(to)]);
    if (!me || !them) throw new HttpsError("not-found", "That account isn't on Artist Sphere anymore.");
    if ((me.blocked || []).includes(to) || (them.blocked || []).includes(uid)) {
      throw new HttpsError("permission-denied", "You can't pay this account.");
    }

    if (bookingId) {
      const b = await db.doc(`bookings/${bookingId}`).get();
      const parties = b.exists ? [b.get("venueId"), b.get("artistId")] : [];
      if (!parties.includes(uid) || !parties.includes(to)) {
        throw new HttpsError("permission-denied", "That booking isn't between you two.");
      }
    }

    const payout = await db.doc(`payouts/${to}`).get();
    const destination = payout.exists ? payout.get("accountId") : "";
    // Checked live with Stripe: an account can be restricted after it was set up.
    const acct = destination ? await stripe().accounts.retrieve(destination) : null;
    if (acct) await saveAccount(to, acct);
    if (!isReady(acct)) {
      throw new HttpsError("failed-precondition", "They can't take payments on Artist Sphere yet. Ask them to open Pay and set up payouts.");
    }

    const [fromName, toName] = await Promise.all([profileName(uid, me.role), profileName(to, them.role)]);
    const q = quote(amount);
    const pi = await stripe().paymentIntents.create({
      amount: q.total,
      currency: "usd",
      automatic_payment_methods: { enabled: true },
      application_fee_amount: q.fee,
      transfer_data: { destination },
      description: `Artist Sphere: ${fromName || "Artist Sphere user"} to ${toName || "Artist Sphere user"}${note ? ` (${note.slice(0, 100)})` : ""}`,
      metadata: { from: uid, to, bookingId, amount: String(amount) },
    });

    await db.doc(`payments/${pi.id}`).set({
      id: pi.id,
      from: uid,
      to,
      fromName,
      toName,
      fromRole: me.role,
      toRole: them.role,
      participants: [uid, to],
      amount: q.amount,
      fee: q.fee,
      total: q.total,
      currency: "usd",
      note,
      bookingId,
      status: "pending",
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });

    return {
      id: pi.id,
      clientSecret: pi.client_secret,
      publishableKey: STRIPE_PUBLISHABLE_KEY.value(),
      amount: q.amount,
      fee: q.fee,
      total: q.total,
    };
  });

  /** Called by the app as soon as the payment sheet closes, so the list updates without waiting for the webhook. */
  const paymentsConfirm = onCall(callable, async (req) => {
    const uid = requireUser(req);
    const id = req.data && req.data.id;
    if (typeof id !== "string" || !/^pi_[A-Za-z0-9]{1,100}$/.test(id)) throw new HttpsError("invalid-argument", "Unknown payment.");
    await limitBoth(req, uid, "paymentsConfirm", 60, 200);
    const snap = await db.doc(`payments/${id}`).get();
    if (!snap.exists || !(snap.get("participants") || []).includes(uid)) throw new HttpsError("not-found", "Unknown payment.");
    const pi = await stripe().paymentIntents.retrieve(id);
    return { status: await syncIntent(pi) };
  });

  // MARK: From Stripe

  /** Stripe tells us when a payment succeeds, fails, is refunded or disputed. Checked by signature. */
  const stripeWebhook = onRequest(
    { secrets: [STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET], cors: false, timeoutSeconds: 30 },
    async (req, res) => {
      if (req.method !== "POST") {
        res.status(405).send("POST only");
        return;
      }
      let event;
      try {
        event = stripe().webhooks.constructEvent(req.rawBody, req.get("stripe-signature"), STRIPE_WEBHOOK_SECRET.value());
      } catch (e) {
        logger.warn("bad stripe signature", { e: e.message });
        res.status(400).send("Bad signature");
        return;
      }
      try {
        const o = event.data.object;
        switch (event.type) {
          case "payment_intent.succeeded":
          case "payment_intent.payment_failed":
          case "payment_intent.canceled":
          case "payment_intent.processing":
            await syncIntent(o);
            break;
          case "charge.refunded":
            // Only a full refund marks it refunded.
            if (o.payment_intent && o.refunded) await syncIntent({ id: o.payment_intent }, "refunded");
            break;
          case "charge.dispute.created":
            if (o.payment_intent) await syncIntent({ id: o.payment_intent }, "disputed");
            break;
          default:
            break;
        }
        res.json({ received: true });
      } catch (e) {
        // 500 makes Stripe retry later.
        logger.error("webhook failed", { type: event.type, e: e.message });
        res.status(500).send("Failed");
      }
    },
  );

  /** Where Stripe's sign-up form sends people when they finish or the link expires: back into the app. */
  const stripeReturn = onRequest({ cors: false, maxInstances: 3 }, (req, res) => {
    const to = req.query.to === "refresh" ? "refresh" : "done";
    res.redirect(302, `artistsphere://payouts/${to}`);
  });

  return { payoutsSetup, payoutsStatus, payoutsDashboard, paymentsCreate, paymentsConfirm, stripeWebhook, stripeReturn };
};

module.exports.quote = quote;
