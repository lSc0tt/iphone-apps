// Artist Sphere payments: artists and venues pay each other through Stripe Connect.
//
// Each user who wants to get paid has a Stripe Express account (payouts/{uid}). A payment is a
// Stripe "destination charge": the payer is charged on Artist Sphere's Stripe account, `amount` goes
// to the recipient's account, and the rest (`fee`) stays with Artist Sphere: Stripe's fee comes out of it, and what's
// left is Artist Sphere's cut (`platform`: 2.9% of the amount up to $75, or 0.5% over $15,000; common.js).
// Stripe pays the recipient out to their bank on its normal schedule.
//
// Payers choose (the app defaults to bank):
//   bank  ACH Direct Debit from a US bank account. Stripe takes 0.8%, at most $5. Up to $50,000.
//         Clears in up to 4 business days ("processing" until then) and can fail if the account is short.
//   card  Card or Apple Pay. Stripe takes 2.9% + 30¢. Up to $10,000. Instant.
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
// payment_intent.processing, charge.refunded and charge.dispute.created, plus for tickets
// checkout.session.completed, checkout.session.expired, checkout.session.async_payment_succeeded
// and checkout.session.async_payment_failed.
//
// Every callable requires a signed-in user and a valid App Check token, checks its input, and is
// rate-limited per user and per IP. The fee math must match PayMath in GigBook/Logic/Payments.swift.
//
// The webhook also carries ticket sales (Stripe Checkout, tickets.js): those events go to
// `onTicketEvent`, which also gets every refund and dispute.

const { FieldValue } = require("firebase-admin/firestore");
const { logger } = require("firebase-functions/v2");
const { onCall, onRequest, HttpsError } = require("firebase-functions/v2/https");
const {
  STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET, STRIPE_PUBLISHABLE_KEY, MIN_CENTS, MAX_CENTS, BANK_MAX_CENTS,
  quote, bankQuote, usd, stripe, projectId, isReady, limiter, requireUser, WEB_ORIGINS,
} = require("./common");

const NOTE_LENGTH = 200;

// The iPhone, Android and web apps call these. CORS allows only Artist Sphere's own site (common.js);
// App Check proves it's the real app or site.
const callable = { enforceAppCheck: true, cors: WEB_ORIGINS, secrets: [STRIPE_SECRET_KEY], timeoutSeconds: 30 };

module.exports = ({ db, push, onTicketEvent }) => {
  const { limitBoth } = limiter(db);

  async function userDoc(uid) {
    const snap = await db.doc(`users/${uid}`).get();
    return snap.exists ? snap.data() : null;
  }

  /** The name on their artist, venue or label profile. */
  async function profileName(uid, role) {
    const collection = role === "artist" ? "artists" : role === "label" ? "labels" : "venues";
    const snap = await db.doc(`${collection}/${uid}`).get();
    return String((snap.exists && snap.get("name")) || "").slice(0, 80);
  }

  /** Copies the Stripe account's state into payouts/{uid}. */
  async function saveAccount(uid, acct) {
    const state = { accountId: acct.id, ready: isReady(acct), detailsSubmitted: Boolean(acct.details_submitted) };
    await db.doc(`payouts/${uid}`).set({ ...state, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    return state;
  }

  /**
   * The user's Stripe customer (needed for bank payments), made the first time. Kept in
   * customers/{uid}, which the app can't read or write (nothing in the rules matches it).
   */
  async function customerFor(uid, email, name) {
    const ref = db.doc(`customers/${uid}`);
    const snap = await ref.get();
    if (snap.exists && snap.get("customerId")) return snap.get("customerId");
    const c = await stripe().customers.create(
      { email: email || undefined, name: name || undefined, metadata: { uid } },
      // Two quick taps make one customer, not two.
      { idempotencyKey: `artistsphere-customer-${uid}` },
    );
    await ref.set({ customerId: c.id, createdAt: FieldValue.serverTimestamp() });
    return c.id;
  }

  const status = (pi) => {
    switch (pi.status) {
      case "succeeded":
        return "succeeded";
      case "canceled":
        return "canceled";
      // A bank payment that's been sent and is clearing (up to 4 business days).
      case "processing":
        return "processing";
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
    let newlySent = null;
    await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) return; // Not one of ours.
      const before = snap.get("status");
      // Once paid, only a refund or dispute changes it; a late "processing" event mustn't undo it.
      if (before === next) return;
      if (["succeeded", "refunded", "disputed"].includes(before) && !["refunded", "disputed"].includes(next)) return;
      // A clearing bank payment can only finish (succeed or fail), not go back to unfinished.
      if (before === "processing" && next === "pending") return;
      t.update(ref, { status: next, updatedAt: FieldValue.serverTimestamp() });
      if (next === "succeeded") newlyPaid = snap.data();
      if (next === "processing") newlySent = snap.data();
    });
    if (newlySent) {
      const p = newlySent;
      await push(p.to, p.from, "Payment on its way",
        `${p.fromName || "Someone"} sent you ${usd(p.amount)} from their bank. It usually clears in about 4 business days.`,
        { type: "payment", paymentId: pi.id },
      ).catch((e) => logger.warn("payment push failed", { id: pi.id, e: e.message }));
    }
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
    // Payouts are for artists and venues (booking payments and ticket sales); fans only buy.
    if (user.role !== "artist" && user.role !== "venue") throw new HttpsError("permission-denied", user.role === "label" ? "Labels pay artists on Artist Sphere; they don't get paid through it." : "Fan accounts don't get paid on Artist Sphere.");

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
        // Two quick taps make one account, not two. The key changes each minute, because Stripe
        // replays a failed answer for 24 hours under the same key, which would block every retry.
        { idempotencyKey: `artistsphere-account-${uid}-${Math.floor(Date.now() / 60000)}` },
      );
      accountId = acct.id;
      await saveAccount(uid, acct);
    }

    // The web app opens Stripe's form in a new tab, and comes back to artistsphere.app/app/pay.
    const web = req.data && req.data.from === "web" ? "&from=web" : "";
    const base = `https://us-central1-${projectId()}.cloudfunctions.net/stripeReturn`;
    const link = await stripe().accountLinks.create({
      account: accountId,
      type: "account_onboarding",
      refresh_url: `${base}?to=refresh${web}`,
      return_url: `${base}?to=done${web}`,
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
    // Older app builds don't send a method; they showed card prices, so they pay by card.
    const method = d.method === "bank" ? "bank" : "card";
    if (d.method !== undefined && d.method !== "bank" && d.method !== "card") {
      throw new HttpsError("invalid-argument", "Pick bank account or card.");
    }
    const max = method === "bank" ? BANK_MAX_CENTS : MAX_CENTS;

    if (typeof to !== "string" || !to || to.length > 128 || to.includes("/")) {
      throw new HttpsError("invalid-argument", "Pick who to pay.");
    }
    if (to === uid) throw new HttpsError("invalid-argument", "You can't pay yourself.");
    if (!Number.isInteger(amount) || amount < MIN_CENTS || amount > max) {
      throw new HttpsError("invalid-argument", method === "card" && Number.isInteger(amount) && amount <= BANK_MAX_CENTS
        ? `Card payments go up to ${usd(MAX_CENTS)}. Pay from a bank account for up to ${usd(BANK_MAX_CENTS)}.`
        : `Payments are ${usd(MIN_CENTS)} to ${usd(max)}.`);
    }
    if (bookingId.length > 128 || bookingId.includes("/")) throw new HttpsError("invalid-argument", "Unknown booking.");
    if (d.note !== undefined && typeof d.note !== "string") throw new HttpsError("invalid-argument", "The note must be text.");

    await limitBoth(req, uid, "paymentsCreate", 20, 60);

    const [me, them] = await Promise.all([userDoc(uid), userDoc(to)]);
    if (!me || !them) throw new HttpsError("not-found", "That account isn't on Artist Sphere anymore.");
    // Venues and labels pay the artists they book. Artists are the ones getting paid, and fans only
    // buy tickets (PayRules in GigBook/Logic/Payments.swift).
    if (me.role !== "venue" && me.role !== "label") throw new HttpsError("permission-denied", "Only venues and labels send payments on Artist Sphere. Artists get paid by whoever books them.");
    if (them.role !== "artist") throw new HttpsError("permission-denied", "Venues and labels can pay artists on Artist Sphere.");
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
    // The fee depends on how they pay, so each payment allows exactly one kind: card (with Apple Pay)
    // at card prices, or a US bank account (ACH Direct Debit) at bank prices.
    const q = method === "bank" ? bankQuote(amount) : quote(amount);
    const methodParams = method === "bank"
      ? {
        payment_method_types: ["us_bank_account"],
        // Stripe needs a customer for bank payments; one per Artist Sphere user.
        customer: await customerFor(uid, req.auth.token.email, fromName),
        // Log in to the bank in Stripe's sheet (instant), rather than waiting days for test deposits.
        payment_method_options: { us_bank_account: { verification_method: "instant" } },
      }
      : { payment_method_types: ["card"] };
    const pi = await stripe().paymentIntents.create({
      amount: q.total,
      currency: "usd",
      ...methodParams,
      application_fee_amount: q.fee,
      transfer_data: { destination },
      description: `Artist Sphere: ${fromName || "Artist Sphere user"} to ${toName || "Artist Sphere user"}${note ? ` (${note.slice(0, 100)})` : ""}`,
      metadata: { from: uid, to, bookingId, amount: String(amount), method },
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
      // Artist Sphere's cut, part of `fee`.
      platform: q.platform,
      total: q.total,
      currency: "usd",
      method,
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
      method,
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
        // Ticket sales: Checkout sessions, and refunds or disputes of ticket orders.
        if (onTicketEvent) await onTicketEvent(event);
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
    // The web app's Pay tab re-checks the account when it comes back into view.
    if (req.query.from === "web") res.redirect(302, `https://artistsphere.app/app/pay?payouts=${to}`);
    else res.redirect(302, `artistsphere://payouts/${to}`);
  });

  return { payoutsSetup, payoutsStatus, payoutsDashboard, paymentsCreate, paymentsConfirm, stripeWebhook, stripeReturn };
};

module.exports.quote = quote;
