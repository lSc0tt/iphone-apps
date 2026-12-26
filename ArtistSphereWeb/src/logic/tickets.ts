// Tickets: artists and venues sell tickets to their own events. A port of GigBook/Logic/Tickets.swift
// and logic/Tickets.kt; the server is firebase/functions/tickets.js.
//   events/{id}                  EventListing  anyone signed in reads
//   events/{id}/tickets/{code}   Ticket        the host reads (the ID is the QR code's secret)
//   ticketOrders/{id}            TicketOrder   the host reads (their guest list)

import { type Role, clipped, hexId } from "./market";
import { type PostPlace, emptyPlace, placeIsValid } from "./social";
import { PayMath } from "./payments";

/**
 * Who buys tickets in the app (and has Your tickets). Fans, and venues buying to other shows.
 * Artists sell tickets to their own shows rather than buy them.
 */
export const canBuyTickets = (role: Role | null | undefined) => role === "venue" || role === "label" || role === "fan";
/** Who sells tickets (makes events): the artists and venues putting on the show. */
export const canSellTickets = (role: Role | null | undefined) => role === "artist" || role === "venue";

/** Limits. firebase/functions/tickets.js checks the same ones. */
export const TicketRules = {
  TITLE_LENGTH: 100,
  DETAILS_LENGTH: 2000,
  TIER_NAME_LENGTH: 60,
  TIER_DETAILS_LENGTH: 200,
  MAX_TIERS: 8,
  MIN_PRICE: 100,
  MAX_PRICE: 100_000,
  MAX_CAPACITY: 100_000,
  MAX_PER_ORDER: 10,
  MAX_DAYS_AHEAD: 730,
  SITE: "https://artistsphere.app",
};

export type EventStatus = "onSale" | "paused" | "cancelled";
export const eventStatusLabel: Record<EventStatus, string> = { onSale: "On sale", paused: "Sales paused", cancelled: "Cancelled" };
export const eventStatusOf = (s: unknown): EventStatus => (s === "paused" || s === "cancelled" ? s : "onSale");

export interface TicketTier {
  id: string;
  name: string;
  price: number;
  capacity: number;
  details: string;
}
export const newTier = (name = "", price = 2000): TicketTier => ({ id: hexId(), name, price, capacity: 100, details: "" });

export interface EventListing {
  id: string;
  hostId: string;
  hostRole: Role;
  hostName: string;
  hostPhotoURL: string;
  title: string;
  details: string;
  startsAt: Date;
  timeZone: string;
  place: PostPlace;
  tiers: TicketTier[];
  sold: Record<string, number>;
  held: Record<string, number>;
  status: EventStatus;
}

export function nextSaturdayNight(now = new Date()): Date {
  const d = new Date(now);
  d.setHours(20, 0, 0, 0);
  d.setDate(d.getDate() + ((6 - d.getDay() + 7) % 7));
  if (d <= now) d.setDate(d.getDate() + 7);
  return d;
}

export const newEvent = (): EventListing => ({
  id: "", hostId: "", hostRole: "artist", hostName: "", hostPhotoURL: "", title: "", details: "",
  startsAt: nextSaturdayNight(), timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone, place: emptyPlace(),
  tiers: [newTier("General admission", 2000)], sold: {}, held: {}, status: "onSale",
});

/** What one ticket costs with every fee (prices are shown all-in, the FTC's rule). */
export const allIn = (price: number) => PayMath.ticketQuote(price, 1).total;

export const tierSold = (e: EventListing, t: TicketTier) => e.sold[t.id] ?? 0;
export const tierHeld = (e: EventListing, t: TicketTier) => e.held[t.id] ?? 0;
export const tierLeft = (e: EventListing, t: TicketTier) => Math.max(0, t.capacity - tierSold(e, t) - tierHeld(e, t));
export const minimumCapacity = (e: EventListing, t: TicketTier) => tierSold(e, t) + tierHeld(e, t);
export const ticketsSold = (e: EventListing) => e.tiers.reduce((s, t) => s + tierSold(e, t), 0);
export const eventCapacity = (e: EventListing) => e.tiers.reduce((s, t) => s + t.capacity, 0);
export const ticketsLeft = (e: EventListing) => e.tiers.reduce((s, t) => s + tierLeft(e, t), 0);
export const isPast = (e: EventListing, now = new Date()) => e.startsAt < now;
export const isCancelled = (e: EventListing) => e.status === "cancelled";
export const canBuy = (e: EventListing, now = new Date()) => e.status === "onSale" && !isPast(e, now) && ticketsLeft(e) > 0;
export const canRemove = (e: EventListing, t: TicketTier) => minimumCapacity(e, t) === 0;
/** The page people without the app buy on. */
export const webURL = (e: EventListing) => (e.id ? `${TicketRules.SITE}/e/${e.id}` : null);

/** "From $22.96 incl. fees", or "$22.96 incl. fees" when every ticket costs the same. */
export function priceLabel(e: EventListing): string {
  const prices = [...new Set(e.tiers.map((t) => t.price))];
  if (!prices.length) return "";
  const shown = `${PayMath.format(allIn(Math.min(...prices)))} incl. fees`;
  return prices.length === 1 ? shown : `From ${shown}`;
}

/** What's wrong before saving, in the words the server would use. */
export function eventProblems(e: EventListing, now = new Date()): string[] {
  const out: string[] = [];
  if (!e.title.trim()) out.push("Give the event a name.");
  if (!e.id && e.startsAt <= now) out.push("The event has to be in the future.");
  if (e.startsAt.getTime() > now.getTime() + TicketRules.MAX_DAYS_AHEAD * 86400_000) out.push("Events can be up to two years ahead.");
  if (!placeIsValid(e.place)) out.push("Pick where it is on the map.");
  if (!e.tiers.length) out.push("Add at least one kind of ticket.");
  if (e.tiers.length > TicketRules.MAX_TIERS) out.push(`Up to ${TicketRules.MAX_TIERS} kinds of ticket.`);
  for (const t of e.tiers) {
    const name = t.name.trim() || "A ticket";
    if (!t.name.trim()) out.push("Every kind of ticket needs a name, like General admission.");
    if (t.price < TicketRules.MIN_PRICE || t.price > TicketRules.MAX_PRICE) {
      out.push(`${name}: tickets are ${PayMath.format(TicketRules.MIN_PRICE)} to ${PayMath.format(TicketRules.MAX_PRICE)}.`);
    }
    if (t.capacity < 1 || t.capacity > TicketRules.MAX_CAPACITY) {
      out.push(`${name}: how many are for sale? (1 to ${TicketRules.MAX_CAPACITY.toLocaleString("en-US")})`);
    } else if (t.capacity < minimumCapacity(e, t)) {
      out.push(`${name}: ${minimumCapacity(e, t)} have already gone, so there must be at least that many.`);
    }
  }
  return out;
}

/** What eventsSave expects. */
export function eventPayload(e: EventListing): Record<string, unknown> {
  const p: Record<string, unknown> = {
    title: clipped(e.title, TicketRules.TITLE_LENGTH),
    details: clipped(e.details, TicketRules.DETAILS_LENGTH),
    startsAt: e.startsAt.getTime(),
    timeZone: e.timeZone,
    place: {
      name: clipped(e.place.name, 120), address: clipped(e.place.address, 300), city: clipped(e.place.city, 80),
      latitude: e.place.latitude, longitude: e.place.longitude,
    },
    tiers: e.tiers.map((t) => ({
      id: t.id, name: clipped(t.name, TicketRules.TIER_NAME_LENGTH), price: t.price, capacity: t.capacity,
      details: clipped(t.details, TicketRules.TIER_DETAILS_LENGTH),
    })),
    status: e.status,
  };
  if (e.id) p.id = e.id;
  return p;
}

export type OrderStatus = "pending" | "paid" | "expired" | "failed" | "refunded" | "disputed";
export const orderStatusLabel: Record<OrderStatus, string> = {
  pending: "Checking out", paid: "Paid", expired: "Not finished", failed: "Not finished", refunded: "Refunded", disputed: "Disputed",
};
export const orderStatusOf = (s: unknown): OrderStatus =>
  (Object.keys(orderStatusLabel) as OrderStatus[]).find((x) => x === s) ?? "pending";

export interface OrderLine {
  tierId: string;
  name: string;
  price: number;
  qty: number;
}

/** One purchase. The host sees these as the guest list. */
export interface TicketOrder {
  id: string;
  eventId: string;
  hostId: string;
  name: string;
  email: string;
  lines: OrderLine[];
  count: number;
  subtotal: number;
  fee: number;
  total: number;
  status: OrderStatus;
}
/** "2 × General admission, 1 × VIP" */
export const orderSummary = (o: { lines: OrderLine[] }) => o.lines.map((l) => `${l.qty} × ${l.name}`).join(", ");

export type TicketStatus = "valid" | "used" | "void";
export const ticketStatusOf = (s: unknown): TicketStatus => (s === "used" || s === "void" ? s : "valid");

export interface Ticket {
  id: string;
  eventId: string;
  orderId: string;
  tierId: string;
  tierName: string;
  holderName: string;
  n: number;
  of: number;
  status: TicketStatus;
}

/** What a ticket's QR code says: "ASTIX1:<event id>:<secret>". functions/tickets.js writes it. */
export const TicketCode = {
  PREFIX: "ASTIX1",
  parse(text: string): [string, string] | null {
    const parts = text.trim().split(":");
    if (parts.length !== 3 || parts[0] !== "ASTIX1") return null;
    const [, event, code] = parts;
    if (event.length < 1 || event.length > 40 || !/^[A-Za-z0-9_]+$/.test(event)) return null;
    if (!/^[0-9a-f]{32}$/.test(code)) return null;
    return [event, code];
  },
  make: (eventId: string, code: string) => `ASTIX1:${eventId}:${code}`,
};

/** What happened when a ticket was scanned at the door. */
export type ScanResult =
  | { kind: "admit"; tier: string; name: string; n: number; of: number }
  | { kind: "used"; at: Date | null; tier: string; name: string }
  | { kind: "void"; tier: string; name: string }
  | { kind: "undone" }
  | { kind: "otherEvent" }
  | { kind: "unknown" };

/** From ticketsCheckIn's reply. */
export function scanResultOf(d: Record<string, unknown>): ScanResult {
  const tier = typeof d.tierName === "string" ? d.tierName : "";
  const name = typeof d.holderName === "string" ? d.holderName : "";
  switch (d.result) {
    case "ok": return { kind: "admit", tier, name, n: Number(d.n) || 1, of: Number(d.of) || 1 };
    case "used": {
      const ms = Number(d.usedAt) || 0;
      return { kind: "used", at: ms > 0 ? new Date(ms) : null, tier, name };
    }
    case "void": return { kind: "void", tier, name };
    case "undone": return { kind: "undone" };
    default: return { kind: "unknown" };
  }
}

export const scanTitle: Record<ScanResult["kind"], string> = {
  admit: "Admit", used: "Already scanned", void: "Refunded ticket", undone: "Scan undone", otherEvent: "Wrong event",
  unknown: "Not a valid ticket",
};

export function scanDetail(r: ScanResult, time: (d: Date) => string): string {
  switch (r.kind) {
    case "admit": {
      const who = [r.tier, r.name || null].filter(Boolean).join(" · ");
      return r.of > 1 ? `${who} (${r.n} of ${r.of})` : who;
    }
    case "used": return `${r.tier}${r.name ? ` · ${r.name}` : ""} was scanned${r.at ? ` at ${time(r.at)}` : ""}.`;
    case "void": return `${r.tier}${r.name ? ` · ${r.name}` : ""}: this order was refunded or disputed.`;
    case "undone": return "That ticket can be scanned again.";
    case "otherEvent": return "This ticket is for a different event.";
    case "unknown": return "This QR code isn't an Artist Sphere ticket for this event.";
  }
}

/** What someone is about to buy: how many of each tier. The server prices it again. */
export type TicketCart = Record<string, number>;
export const cartCount = (c: TicketCart) => Object.values(c).reduce((a, b) => a + b, 0);
export const cartSubtotal = (c: TicketCart, e: EventListing) => e.tiers.reduce((s, t) => s + t.price * (c[t.id] ?? 0), 0);
export const cartQuote = (c: TicketCart, e: EventListing) => (cartCount(c) === 0 ? null : PayMath.ticketQuote(cartSubtotal(c, e), cartCount(c)));
/** The most of `t` that can be picked: what's left, within the per-order limit. */
export const cartMaximum = (c: TicketCart, t: TicketTier, e: EventListing) =>
  Math.max(0, Math.min(tierLeft(e, t), TicketRules.MAX_PER_ORDER - (cartCount(c) - (c[t.id] ?? 0))));

export function cartSet(c: TicketCart, t: TicketTier, n: number, e: EventListing): TicketCart {
  const v = Math.min(Math.max(n, 0), cartMaximum(c, t, e));
  const next = { ...c };
  if (v === 0) delete next[t.id];
  else next[t.id] = v;
  return next;
}

/** Drops tiers that are gone, and trims picks to what's left (the event changes live). */
export function cartFit(c: TicketCart, e: EventListing): TicketCart {
  const out: TicketCart = {};
  for (const [id, n] of Object.entries(c)) {
    const tier = e.tiers.find((t) => t.id === id);
    if (!tier) continue;
    const v = Math.min(n, tierLeft(e, tier));
    if (v > 0) out[id] = v;
  }
  return out;
}

/** What ticketsBuy expects. */
export const cartItems = (c: TicketCart) => Object.keys(c).sort().map((tierId) => ({ tierId, qty: c[tierId] }));

/** One ticket the signed-in user bought in the app, from ticketsMine / ticketsConfirm. */
export interface BoughtTicket {
  id: string;
  tierName: string;
  holderName: string;
  n: number;
  of: number;
  status: TicketStatus;
  qr: string;
}
/** The first 8 characters, for reading out at the door if the code won't scan. */
export const ticketShort = (t: BoughtTicket) => t.id.slice(0, 8).toUpperCase();

export interface BoughtOrder {
  id: string;
  status: OrderStatus;
  name: string;
  lines: OrderLine[];
  count: number;
  subtotal: number;
  fee: number;
  total: number;
  event: {
    id: string;
    hostId: string;
    title: string;
    details: string;
    startsAt: Date;
    placeName: string;
    placeAddress: string;
    hostName: string;
    /** onSale, paused, cancelled or past. */
    status: string;
  } | null;
  tickets: BoughtTicket[];
}

const str = (v: unknown) => (typeof v === "string" ? v : "");
const num = (v: unknown, d = 0) => (typeof v === "number" && Number.isFinite(v) ? v : d);

export function boughtOrderOf(d: Record<string, any>): BoughtOrder | null {
  if (typeof d?.id !== "string") return null;
  const lines: OrderLine[] = (Array.isArray(d.lines) ? d.lines : []).map((l: any) => ({
    tierId: str(l?.tierId), name: str(l?.name), price: num(l?.price), qty: num(l?.qty),
  }));
  const e = d.event;
  const event = e && typeof e.id === "string"
    ? {
      id: e.id, hostId: str(e.hostId), title: str(e.title), details: str(e.details),
      startsAt: e.startsAt ? new Date(e.startsAt) : new Date(0),
      placeName: str(e.place?.name), placeAddress: str(e.place?.address), hostName: str(e.hostName), status: str(e.status),
    }
    : null;
  const tickets: BoughtTicket[] = (Array.isArray(d.tickets) ? d.tickets : [])
    .filter((t: any) => typeof t?.id === "string" && typeof t?.qr === "string")
    .map((t: any) => ({
      id: t.id, tierName: str(t.tierName), holderName: str(t.holderName), n: num(t.n, 1), of: num(t.of, 1),
      status: ticketStatusOf(t.status), qr: t.qr,
    }));
  return {
    id: d.id, status: orderStatusOf(d.status), name: str(d.name), lines,
    count: num(d.count, lines.reduce((s, l) => s + l.qty, 0)), subtotal: num(d.subtotal), fee: num(d.fee), total: num(d.total),
    event, tickets,
  };
}

/** Still to go to (not over, not cancelled, not refunded). */
export const isUpcomingOrder = (o: BoughtOrder, now = new Date()) =>
  !!o.event && o.status === "paid" && o.event.status !== "cancelled" && o.event.startsAt.getTime() + 6 * 3600_000 > now.getTime();

/** Why these tickets won't get anyone in, if they won't. */
export function orderNote(o: BoughtOrder): string | null {
  if (o.status === "refunded") return "Refunded";
  if (o.status === "disputed") return "Disputed";
  if (o.event?.status === "cancelled") return "Event cancelled";
  return null;
}

/** Coming up first (soonest first), then the rest (latest first). */
export function sortOrders(orders: BoughtOrder[], now = new Date()): [BoughtOrder[], BoughtOrder[]] {
  const date = (o: BoughtOrder) => o.event?.startsAt.getTime() ?? 0;
  return [
    orders.filter((o) => isUpcomingOrder(o, now)).sort((a, b) => date(a) - date(b)),
    orders.filter((o) => !isUpcomingOrder(o, now)).sort((a, b) => date(b) - date(a)),
  ];
}

export const TicketMath = {
  /** Paid tickets and what the host gets for them. */
  sales(orders: TicketOrder[]): [number, number] {
    const paid = orders.filter((o) => o.status === "paid");
    return [paid.reduce((s, o) => s + o.count, 0), paid.reduce((s, o) => s + o.subtotal, 0)];
  },
  checkedIn: (tickets: Ticket[]) => tickets.filter((t) => t.status === "used").length,
  guests: (orders: TicketOrder[]) =>
    orders.filter((o) => o.status === "paid").sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase())),
  scanned: (o: TicketOrder, tickets: Ticket[]) => tickets.filter((t) => t.orderId === o.id && t.status === "used").length,
  upcoming: (events: EventListing[], now = new Date()) =>
    events.filter((e) => !isCancelled(e) && !isPast(e, now)).sort((a, b) => a.startsAt.getTime() - b.startsAt.getTime()),
};
