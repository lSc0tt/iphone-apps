// Claiming a venue page we made from public listings before the venue joined (tools/seed-venues.mjs).
//
// Each seeded venue has an Auth account with a placeholder email (…@venues.artistsphere.app) and no
// password, so nobody can sign in to it, and `unclaimed: true` on venues/{uid}, which turns off
// booking requests and messages to it (firestore.rules) and shows "Not on Artist Sphere yet" in the apps.
// The venue gets a claim code (on a flyer, by text or by email). At artistsphere.app/claim they enter
// it with their own email and a password; this sets both on the account and clears `unclaimed`. Then
// they sign in to the app like anyone else.
//
// Firestore (no app access, see firestore.rules):
//   venueClaims/{sha256 of the code}  { uid, name, kind?, createdAt, claimingAt? }
// `kind: "label"` for label pages (tools/seed-labels.mjs), which live in labels/{uid}; otherwise a venue.
//
// Routes, through the artistsphere.app/api/claim/** rewrite (same origin, so the site's CSP allows it):
//   POST /api/claim/check  { code }                    -> { name }
//   POST /api/claim        { code, email, password }   -> { ok: true, name, email }

const crypto = require("node:crypto");
const { logger } = require("firebase-functions/v2");
const { onRequest, HttpsError } = require("firebase-functions/v2/https");
const { getAuth } = require("firebase-admin/auth");
const { FieldValue } = require("firebase-admin/firestore");
const { limiter, WEB_ORIGINS } = require("./common");

// No 0/O or 1/I, so codes read out over the phone or off a flyer don't get mixed up.
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const CODE_LENGTH = 10; // 32^10 ≈ 10^15 codes; with the rate limit below, guessing one is hopeless.

const normalizeCode = (s) => String(s || "").toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 40);
const hashCode = (code) => crypto.createHash("sha256").update(normalizeCode(code)).digest("hex");
/** A new code, shown in groups of five: "ABCDE-FGH23". */
function newCode() {
  let c = "";
  for (let i = 0; i < CODE_LENGTH; i++) c += CODE_ALPHABET[crypto.randomInt(CODE_ALPHABET.length)];
  return `${c.slice(0, 5)}-${c.slice(5)}`;
}

const EMAIL = /^[^\s@]{1,64}@[^\s@]{1,190}\.[A-Za-z]{2,24}$/;
const PLACEHOLDER_DOMAIN = "venues.artistsphere.app";
const bad = (msg) => new HttpsError("invalid-argument", msg);

module.exports = ({ db }) => {
  const { limit } = limiter(db);
  const hour = 3600 * 1000;

  async function lookup(code) {
    if (normalizeCode(code).length !== CODE_LENGTH) throw bad("Claim codes are 10 letters and numbers, like ABCDE-FGH23.");
    const ref = db.doc(`venueClaims/${hashCode(code)}`);
    const snap = await ref.get();
    if (!snap.exists) throw new HttpsError("not-found", "That code doesn't match a venue or label. Check it and try again.");
    return { ref, claim: snap.data() };
  }

  async function check(body) {
    const { claim } = await lookup(body.code);
    return { name: claim.name };
  }

  async function claim(body) {
    const email = String(body.email || "").trim().toLowerCase();
    const password = String(body.password || "");
    if (!EMAIL.test(email)) throw bad("Enter a valid email address.");
    if (email.endsWith("@" + PLACEHOLDER_DOMAIN)) throw bad("Use your own email address.");
    if (password.length < 8 || password.length > 128) throw bad("Use a password of at least 8 characters.");
    const { ref } = await lookup(body.code);

    // Hold the code while we change the account, so two people can't claim it at once.
    const held = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) throw new HttpsError("not-found", "That code was just used.");
      const at = snap.get("claimingAt");
      if (at && at.toMillis() > Date.now() - 60 * 1000) throw new HttpsError("aborted", "Someone is claiming this page right now. Try again in a minute.");
      t.update(ref, { claimingAt: FieldValue.serverTimestamp() });
      return snap.data();
    });

    try {
      await getAuth().updateUser(held.uid, { email, password, emailVerified: false });
    } catch (e) {
      await ref.update({ claimingAt: FieldValue.delete() }).catch(() => {});
      if (e.code === "auth/email-already-exists") {
        throw new HttpsError("already-exists",
          "That email already has an Artist Sphere account. Use a different email, or write to contact@artistsphere.app and we'll move the page to your account.");
      }
      if (e.code === "auth/invalid-email") throw bad("Enter a valid email address.");
      if (e.code === "auth/invalid-password") throw bad("Use a password of at least 8 characters.");
      throw e;
    }

    const batch = db.batch();
    const collection = held.kind === "label" ? "labels" : "venues";
    batch.update(db.doc(`${collection}/${held.uid}`), { unclaimed: FieldValue.delete(), updatedAt: FieldValue.serverTimestamp() });
    batch.delete(ref);
    await batch.commit();
    logger.info(`${held.kind === "label" ? "label" : "venue"} claimed`, { uid: held.uid, name: held.name });
    return { ok: true, name: held.name, email };
  }

  const claimApi = onRequest({ cors: false, timeoutSeconds: 30, maxInstances: 3 }, async (req, res) => {
    res.set("Cache-Control", "no-store");
    res.set("X-Content-Type-Options", "nosniff");
    const origin = req.get("origin");
    if (origin && !WEB_ORIGINS.includes(origin)) {
      res.status(403).json({ error: "Not allowed." });
      return;
    }
    const ip = String(req.ip || "unknown");
    const route = req.path.replace(/^\/api\/claim/, "").replace(/\/+$/, "");
    try {
      if (req.method !== "POST") throw new HttpsError("not-found", "Not found.");
      if (!req.is("application/json") || typeof req.body !== "object" || !req.body) throw bad("Send JSON.");
      let out;
      if (route === "/check") {
        await limit(`claimCheck_ip_${ip}`, 30, hour);
        out = await check(req.body);
      } else if (route === "") {
        await limit(`claim_ip_${ip}`, 10, hour);
        out = await claim(req.body);
      } else {
        throw new HttpsError("not-found", "Not found.");
      }
      res.json(out);
    } catch (e) {
      if (e instanceof HttpsError) {
        res.status(e.httpErrorCode.status).json({ error: e.message });
      } else {
        logger.error("claimApi failed", { route, e: e.message });
        res.status(500).json({ error: "Something went wrong. Try again." });
      }
    }
  });

  return { claimApi };
};

module.exports.newCode = newCode;
module.exports.hashCode = hashCode;
module.exports.normalizeCode = normalizeCode;
module.exports.PLACEHOLDER_DOMAIN = PLACEHOLDER_DOMAIN;
