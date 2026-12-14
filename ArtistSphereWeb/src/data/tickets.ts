// Events and tickets. Every write goes through the Cloud Functions in firebase/functions/tickets.js
// (sign-in and App Check required), which keep the ticket counts honest; the app only reads
// Firestore. A port of data/TicketsData.kt.

import { collection, doc, getDocs, limit, onSnapshot, orderBy, query, where } from "firebase/firestore";
import {
  type BoughtOrder, type EventListing, type EventStatus, type ScanResult, type Ticket, type TicketCart, type TicketOrder,
  TicketCode, boughtOrderOf, cartCount, cartItems, eventPayload, eventProblems, scanResultOf,
} from "../logic/tickets";
import { PayMath } from "../logic/payments";
import { cartQuote } from "../logic/tickets";
import { MarketError, call, db, quietly } from "./backend";
import * as C from "./codec";
import { presentStripe } from "./pay";

export type Purchase = { kind: "bought"; order: BoughtOrder } | { kind: "cancelled" };

export const Tickets = {
  /** Creates or updates an event; returns its ID. */
  async save(e: EventListing): Promise<string> {
    const problems = eventProblems(e);
    if (problems.length) throw new MarketError(problems.join("\n"));
    const d = await call<{ id?: string }>("eventsSave", eventPayload(e));
    if (!d.id) throw new MarketError("Couldn't save the event. Try again.");
    return d.id;
  },

  setStatus: (e: EventListing, status: EventStatus) => call("eventsSave", eventPayload({ ...e, status })),

  /** Only for events nobody has bought tickets to. */
  delete: (id: string) => call("eventsDelete", { id }),

  /** Deleting the account: unsold events go; events with sales are cancelled. */
  deleteAll: () => quietly(() => call("eventsDeleteAll")),

  /** Scans a ticket at the door. `undo` lets it be scanned again (a mistaken scan). */
  async checkIn(eventId: string, scanned: string, undo = false): Promise<ScanResult> {
    const parsed = TicketCode.parse(scanned);
    if (!parsed) return { kind: "unknown" };
    if (parsed[0] !== eventId) return { kind: "otherEvent" };
    return scanResultOf(await call("ticketsCheckIn", { eventId, code: parsed[1], undo }));
  },

  /** Holds the tickets, shows Stripe's payment form (card, Apple Pay or Google Pay), and finishes the order. */
  async buy(e: EventListing, cart: TicketCart, name: string): Promise<Purchase> {
    if (cartCount(cart) === 0) throw new MarketError("Pick your tickets.");
    const d = await call<{ orderId?: string; clientSecret?: string; publishableKey?: string }>("ticketsBuy", {
      eventId: e.id, items: cartItems(cart), name: name.trim().slice(0, 80),
    });
    if (!d.orderId || !d.clientSecret || !d.publishableKey) throw new MarketError("Ticket sales aren't set up on the server yet.");
    const cancel = () => quietly(() => call("ticketsConfirm", { orderId: d.orderId, cancel: true }));
    let result;
    try {
      result = await presentStripe({
        clientSecret: d.clientSecret, publishableKey: d.publishableKey, delayed: false,
        title: e.title, amountLabel: PayMath.format(cartQuote(cart, e)?.total ?? 0),
      });
    } catch (err) {
      await cancel();
      throw err;
    }
    if (result !== "completed") {
      await cancel();
      return { kind: "cancelled" };
    }
    // Makes the tickets now rather than waiting for Stripe's webhook. If this fails, the webhook
    // still makes them, and they show in Your tickets.
    const o = await quietly(async () => boughtOrderOf(await call("ticketsConfirm", { orderId: d.orderId })));
    if (!o) throw new MarketError("You've paid. Your tickets will show in Your tickets in a moment.");
    return { kind: "bought", order: o };
  },

  /** Tickets the signed-in user bought in the apps or here. */
  async mine(): Promise<BoughtOrder[]> {
    const d = await call<{ orders?: unknown[] }>("ticketsMine");
    return (d.orders ?? []).map((o) => boughtOrderOf(o as Record<string, unknown>)).filter((o): o is BoughtOrder => !!o);
  },

  listenMine(uid: string, onChange: (e: EventListing[]) => void) {
    return onSnapshot(query(collection(db, "events"), where("hostId", "==", uid), orderBy("startsAt"), limit(300)),
      (snap) => onChange(snap.docs.map((d) => C.event(C.fields(d)!))), () => {});
  },

  /** Someone's events, for their profile. */
  events: async (by: string) =>
    (await getDocs(query(collection(db, "events"), where("hostId", "==", by), orderBy("startsAt"), limit(100)))).docs.map((d) => C.event(C.fields(d)!)),

  listenEvent(id: string, onChange: (e: EventListing | null) => void) {
    return onSnapshot(doc(db, "events", id), (s) => {
      const d = C.fields(s);
      onChange(d ? C.event(d) : null);
    }, () => {});
  },

  /** The guest list. The rules only let the host read orders, so the query names them. */
  listenOrders(eventId: string, hostId: string, onChange: (o: TicketOrder[]) => void) {
    return onSnapshot(query(collection(db, "ticketOrders"), where("eventId", "==", eventId), where("hostId", "==", hostId), limit(2000)),
      (snap) => onChange(snap.docs.map((d) => C.order(C.fields(d)!))), () => {});
  },

  listenTickets(eventId: string, onChange: (t: Ticket[]) => void) {
    return onSnapshot(query(collection(db, "events", eventId, "tickets"), limit(5000)),
      (snap) => onChange(snap.docs.map((d) => C.ticket(C.fields(d)!))), () => {});
  },
};
