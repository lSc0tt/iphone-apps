// Payments between artists and venues through Stripe Connect. A port of GigBook/Logic/Payments.swift
// and logic/Payments.kt; the server side is firebase/functions/payments.js and common.js. The fee
// numbers must match all of them.
//   payouts/{uid}     PayoutAccount   the user's Stripe account and whether it can be paid
//   payments/{id}     Payment         one payment (the ID is Stripe's PaymentIntent ID)

import type { Booking, Role } from "./market";
import type { Chat } from "./connect";
import { chatIsEmpty, chatOther, chatOtherName, chatOtherPhoto, chatOtherRole } from "./connect";

export const PayMath = {
  CARD_PERMILLE: 29,
  CARD_FIXED_CENTS: 30,
  BANK_PERMILLE: 8,
  BANK_CAP_CENTS: 500,
  PLATFORM_PERMILLE: 29,
  PLATFORM_CAP_CENTS: 7500,
  PLATFORM_FLOOR_PERMILLE: 5,
  TICKET_PERMILLE: 50,
  TICKET_FIXED_CENTS: 99,
  MIN_CENTS: 100,
  MAX_CENTS: 1_000_000,
  BANK_MAX_CENTS: 5_000_000,

  platformCut(amount: number): number {
    const cap = Math.max(7500, Math.floor((amount * 5 + 500) / 1000));
    return Math.min(cap, Math.floor((amount * 29 + 500) / 1000));
  },

  /** The smallest card charge that still leaves `amount` (plus the platform cut) after Stripe's card fee. */
  charge(amount: number, platform: number): Quote {
    const net = amount + platform + 30;
    const total = Math.floor((net * 1000 + (1000 - 29) - 1) / (1000 - 29));
    return { amount, platform, fee: total - amount, total };
  },

  quote(amount: number, method: PayMethod = "card"): Quote {
    if (method === "bank") return PayMath.bankQuote(amount);
    return PayMath.charge(amount, PayMath.platformCut(amount));
  },

  bankQuote(amount: number): Quote {
    const platform = PayMath.platformCut(amount);
    const net = amount + platform;
    let total = Math.floor((net * 1000 + (1000 - 8) - 1) / (1000 - 8));
    if (total - net > 500) total = net + 500;
    return { amount, platform, fee: total - amount, total };
  },

  max: (method: PayMethod) => (method === "bank" ? 5_000_000 : 1_000_000),

  ticketQuote: (subtotal: number, count: number) =>
    PayMath.charge(subtotal, Math.floor((subtotal * 50 + 500) / 1000) + 99 * count),

  cents: (dollars: number) => (Number.isFinite(dollars) ? Math.round(dollars * 100) : 0),
  dollars: (cents: number) => cents / 100,

  /** Why this amount can't be sent this way, or null if it's fine. */
  problem(cents: number, method: PayMethod = "card"): string | null {
    if (cents < 100) return `The smallest payment is ${PayMath.format(100)}.`;
    if (method === "card" && cents > 1_000_000 && cents <= 5_000_000) {
      return `Card payments go up to ${PayMath.format(1_000_000)}. Pay from a bank account for up to ${PayMath.format(5_000_000)}.`;
    }
    const most = PayMath.max(method);
    if (cents > most) return `The largest payment is ${PayMath.format(most)}. Split it into more than one.`;
    return null;
  },

  /** Payments are in US dollars wherever you are. */
  format: (cents: number) => usd.format(cents / 100),

  /** The venue fee as one published rule, built from the constants above so it can't drift from them. */
  get feeRule(): string {
    const pct = (p: number) => (p % 10 === 0 ? `${p / 10}%` : `${Math.floor(p / 10)}.${p % 10}%`);
    const m = PayMath;
    return `Artists keep 100%. The venue pays a service fee on top: Artist Sphere's ${pct(m.PLATFORM_PERMILLE)} `
      + `(at most ${m.format(m.PLATFORM_CAP_CENTS)} a gig) plus payment processing, which is ${pct(m.BANK_PERMILLE)} `
      + `(at most ${m.format(m.BANK_CAP_CENTS)}) from a bank account or ${pct(m.CARD_PERMILLE)} + ${m.CARD_FIXED_CENTS}¢ by card.`;
  },
};

const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });

/** amount: what the recipient gets; platform: Artist Sphere's cut; fee: what the payer adds; total: charged. */
export interface Quote {
  amount: number;
  platform: number;
  fee: number;
  total: number;
}

/** Money in the user's own format (the gig tracker and asking prices). */
export function money(v: number): string {
  return localMoney.format(v);
}
const localMoney = new Intl.NumberFormat(undefined, { style: "currency", currency: guessCurrency() });
function guessCurrency(): string {
  try {
    const region = new Intl.Locale(navigator.language).maximize().region;
    const map: Record<string, string> = { GB: "GBP", CA: "CAD", AU: "AUD", NZ: "NZD", IE: "EUR", DE: "EUR", FR: "EUR", ES: "EUR", IT: "EUR", NL: "EUR", MX: "MXN", JP: "JPY" };
    return (region && map[region]) || "USD";
  } catch {
    return "USD";
  }
}

export const priceText = (p: number) => (p > 0 ? money(p) : "Ask");

export type PayMethod = "bank" | "card";
export const payMethodLabel: Record<PayMethod, string> = { bank: "Bank account", card: "Card, Apple Pay or Google Pay" };
export const payMethodOf = (s: unknown): PayMethod | null => (s === "bank" || s === "card" ? s : null);

export type PaymentStatus = "pending" | "processing" | "succeeded" | "failed" | "canceled" | "refunded" | "disputed";
export const paymentStatusLabel: Record<PaymentStatus, string> = {
  pending: "Not finished", processing: "On its way", succeeded: "Paid", failed: "Failed", canceled: "Canceled",
  refunded: "Refunded", disputed: "Disputed",
};
export const paymentStatusOf = (s: unknown): PaymentStatus =>
  (Object.keys(paymentStatusLabel) as PaymentStatus[]).find((x) => x === s) ?? "pending";

export interface Payment {
  id: string;
  from: string;
  to: string;
  fromName: string;
  toName: string;
  fromRole: Role;
  toRole: Role;
  participants: string[];
  /** Cents: what the recipient gets, the service fee, what the payer was charged. */
  amount: number;
  fee: number;
  total: number;
  currency: string;
  method: PayMethod | null;
  note: string;
  bookingId: string;
  status: PaymentStatus;
  createdAt: Date;
  updatedAt: Date;
}
export const PAYMENT_NOTE_LENGTH = 200;
export const paymentOther = (p: Payment, me: string) => (me === p.from ? p.to : p.from);
export const paymentOtherName = (p: Payment, me: string) => (me === p.from ? p.toName : p.fromName);

export const PaymentList = {
  /** An unfinished payment shows to the payer for an hour, then goes. */
  PENDING_SHOWN_MS: 3600_000,

  visible(list: Payment[], me: string, blocked: Set<string>, now = new Date()): Payment[] {
    return list.filter((p) => {
      if ((p.from !== me && p.to !== me) || blocked.has(paymentOther(p, me))) return false;
      switch (p.status) {
        case "canceled": return false;
        case "pending": return p.from === me && now.getTime() - p.createdAt.getTime() < 3600_000;
        case "failed": return p.from === me || p.method === "bank";
        default: return true;
      }
    }).sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime());
  },

  paidCents(list: Payment[], booking: string, to: string): number {
    if (!booking) return 0;
    return list.filter((p) => p.bookingId === booking && p.to === to && p.status === "succeeded").reduce((s, p) => s + p.amount, 0);
  },

  totals(list: Payment[], me: string, year: number): [number, number] {
    let r = 0, s = 0;
    for (const p of list) {
      if (p.status !== "succeeded" || p.createdAt.getFullYear() !== year) continue;
      if (p.to === me) r += p.amount;
      if (p.from === me) s += p.amount;
    }
    return [r, s];
  },
};

/** Someone you can pay: the other side of your bookings and chats. */
export interface PayPerson {
  uid: string;
  name: string;
  role: Role;
  photoURL: string;
}

/**
 * Who pays whom. Venues pay the artists they book; artists are the ones getting paid, and fans only
 * buy tickets. firebase/functions/payments.js (paymentsCreate) checks the same.
 */
export const PayRules = {
  canPay: (r: Role | null | undefined) => r === "venue" || r === "label",
  canBePaid: (r: Role | null | undefined) => r === "artist",
  /** Sets up payouts (a Stripe account) to receive booking payments or ticket money. */
  getsPaid: (r: Role | null | undefined) => r === "artist" || r === "venue",
};

/**
 * Artists a venue has booked or messaged: most recent first, one entry each, nobody blocked, never
 * me. Empty for anyone who isn't a venue (PayRules).
 */
export function payPeople(bookings: Booking[], chats: Chat[], me: string, myRole: Role, blocked: Set<string>): PayPerson[] {
  if (!PayRules.canPay(myRole)) return [];
  const out: [PayPerson, number][] = [];
  const add = (p: PayPerson, at: number) => {
    if (!p.uid || p.uid === me || blocked.has(p.uid) || !p.name.trim() || !PayRules.canBePaid(p.role)) return;
    const i = out.findIndex((x) => x[0].uid === p.uid);
    if (i >= 0) {
      let [person, time] = out[i];
      if (time < at) time = at;
      if (!person.photoURL) person = { ...person, photoURL: p.photoURL };
      out[i] = [person, time];
    } else out.push([p, at]);
  };
  // Bookings are always between an artist and a venue, so a venue's other side is the artist.
  for (const b of bookings) {
    if (b.venueId === me) add({ uid: b.artistId, name: b.artistName, role: "artist", photoURL: "" }, b.updatedAt.getTime());
  }
  for (const c of chats) {
    if (c.members.includes(me) && !chatIsEmpty(c)) {
      add({ uid: chatOther(c, me), name: chatOtherName(c, me), role: chatOtherRole(c, me), photoURL: chatOtherPhoto(c, me) }, c.lastAt.getTime());
    }
  }
  return out.sort((a, b) => b[1] - a[1]).map((x) => x[0]);
}

/** Where the user's own Stripe account stands. */
export interface PayoutAccount {
  accountId: string;
  ready: boolean;
  detailsSubmitted: boolean;
}
export type PayoutStage = "none" | "unfinished" | "ready";
export const payoutStage = (p: PayoutAccount | null): PayoutStage =>
  !p ? "none" : p.ready ? "ready" : p.accountId ? "unfinished" : "none";
