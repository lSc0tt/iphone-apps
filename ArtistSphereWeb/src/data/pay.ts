// Payments through Stripe Connect. The Stripe calls happen in firebase/functions/payments.js, which
// holds the secret key; the browser only sees a payment's one-time client secret and Stripe's
// publishable key, both handed out by the Cloud Function. A port of data/PayData.kt.
//
// Where the phones show Stripe's payment sheet, the web shows Stripe's Payment Element in a dialog
// (ui/StripeDialog.tsx). Card, Apple Pay, Google Pay and bank accounts all happen inside Stripe's
// own frames; Artist Sphere never sees card or bank details.

import { collection, doc, getDoc, limit, onSnapshot, orderBy, query, where } from "firebase/firestore";
import {
  type Payment, type PayMethod, type PayoutAccount, PAYMENT_NOTE_LENGTH, PayMath, PaymentList, payoutStage,
} from "../logic/payments";
import { MarketError, call, db, quietly } from "./backend";
import * as C from "./codec";
import { Store } from "./store";

const UNREACHABLE = "Payments aren't reachable right now. Check your connection and try again.";

/** What the Stripe dialog needs to show a payment. Answered by ui/StripeDialog. */
export interface StripeRequest {
  clientSecret: string;
  publishableKey: string;
  /** Bank payments clear later ("processing"); card payments finish now. */
  delayed: boolean;
  title: string;
  amountLabel: string;
}
export type StripeResult = "completed" | "canceled";
/** Set by the app shell: shows the dialog and resolves when it closes. */
export const stripeDialog = { present: null as null | ((r: StripeRequest) => Promise<StripeResult>) };

export async function presentStripe(r: StripeRequest): Promise<StripeResult> {
  if (!stripeDialog.present) throw new MarketError("Couldn't open the payment window.");
  return stripeDialog.present(r);
}

export const Pay = {
  /** Stripe's sign-up page for this user's payout account (made the first time). */
  async setupLink(): Promise<string> {
    const d = await call<{ url?: string }>("payoutsSetup", { from: "web" }, UNREACHABLE);
    if (!d.url) throw new MarketError("Stripe didn't return a sign-up link. Try again.");
    return d.url;
  },

  /** Asks Stripe where the account stands and saves it to payouts/{uid}. */
  refreshPayouts: async () => C.payout(await call("payoutsStatus", {}, UNREACHABLE)),

  /** A one-time link into the user's Stripe dashboard (balance, payouts, bank, tax forms). */
  async dashboardLink(): Promise<string> {
    const d = await call<{ url?: string }>("payoutsDashboard", {}, UNREACHABLE);
    if (!d.url) throw new MarketError("Couldn't open your payouts. Try again.");
    return d.url;
  },

  listenPayout(uid: string, onChange: (p: PayoutAccount | null) => void) {
    return onSnapshot(doc(db, "payouts", uid), (s) => {
      const d = C.fields(s);
      onChange(d ? C.payout(d) : null);
    }, () => {});
  },

  /** Whether `uid` has finished setting up payouts. A hint for the screen; the server checks again. */
  canBePaid: async (uid: string) => (await quietly(async () => (await getDoc(doc(db, "payouts", uid))).get("ready") === true)) ?? false,

  /** Starts a payment and shows Stripe's payment form. True if it went through (bank: was sent). */
  async pay(to: string, toName: string, cents: number, note: string, bookingId: string, method: PayMethod): Promise<boolean> {
    const problem = PayMath.problem(cents, method);
    if (problem) throw new MarketError(problem);
    const d = await call<{ id?: string; clientSecret?: string; publishableKey?: string; total?: number }>("paymentsCreate", {
      to, amount: cents, note: note.trim().slice(0, PAYMENT_NOTE_LENGTH), bookingId, method,
    }, UNREACHABLE);
    if (!d.id || !d.clientSecret || !d.publishableKey) throw new MarketError("Payments aren't set up on the server yet.");
    const result = await presentStripe({
      clientSecret: d.clientSecret, publishableKey: d.publishableKey, delayed: method === "bank",
      title: `Pay ${toName}`, amountLabel: PayMath.format(d.total ?? PayMath.quote(cents, method).total),
    });
    // Update the list now rather than waiting for Stripe's webhook. Best effort.
    await quietly(() => call("paymentsConfirm", { id: d.id }));
    return result === "completed";
  },

  listenPayments(uid: string, onChange: (p: Payment[]) => void) {
    return onSnapshot(query(collection(db, "payments"), where("participants", "array-contains", uid), orderBy("createdAt", "desc"), limit(300)),
      (snap) => onChange(snap.docs.map((d) => C.payment(C.fields(d)!))), () => {});
  },
};

/** The signed-in user's payments and payout account, kept live. */
export const PayModel = {
  payments: new Store<Payment[]>([]),
  payout: new Store<PayoutAccount | null>(null),
  loaded: new Store(false),
  offs: [] as (() => void)[],
  uid: "",

  start(uid: string) {
    if (this.uid === uid) return;
    this.stop();
    this.uid = uid;
    this.offs = [
      Pay.listenPayments(uid, (p) => { this.payments.set(p); this.loaded.set(true); }),
      Pay.listenPayout(uid, (p) => this.payout.set(p)),
    ];
  },

  stop() {
    this.offs.forEach((o) => o());
    this.offs = [];
    this.uid = "";
    this.payments.set([]);
    this.payout.set(null);
    this.loaded.set(false);
  },

  stage: () => payoutStage(PayModel.payout.get()),
  visible: (blocked: Set<string>) => PaymentList.visible(PayModel.payments.get(), PayModel.uid, blocked),
  forBooking: (id: string) => PaymentList.visible(PayModel.payments.get(), PayModel.uid, new Set()).filter((p) => p.bookingId === id),
};
