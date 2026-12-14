// The gig tracker's gigs, kept in this browser (nothing leaves the computer), plus the home address
// and settings. Like the phone apps, gigs from accepted bookings are added for you. Each browser has
// its own gig list, as each phone does. A port of data/GigStore.kt.

import type { Booking } from "../logic/market";
import { type Payment, PayMath, PaymentList } from "../logic/payments";
import { type Gig, GigPlan, gigFromBooking, gigStatus, gigTitle } from "../logic/gigs";
import { money } from "../logic/payments";
import { prefs } from "./backend";
import { notifyLocal } from "./push";
import { Store } from "./store";

const KEY = "gigs";

function load(): Gig[] {
  try {
    const raw = prefs.get(KEY);
    const list = raw ? JSON.parse(raw) : [];
    return Array.isArray(list) ? list : [];
  } catch {
    return [];
  }
}

export const GigStore = {
  gigs: new Store<Gig[]>(load()),

  save(list: Gig[]) {
    GigStore.gigs.set(list);
    prefs.set(KEY, JSON.stringify(list));
    Reminders.reschedule();
  },

  upsert(g: Gig) {
    const list = GigStore.gigs.get();
    GigStore.save(list.some((x) => x.uid === g.uid) ? list.map((x) => (x.uid === g.uid ? g : x)) : [...list, g]);
  },

  delete(g: Gig) {
    GigStore.save(GigStore.gigs.get().filter((x) => x.uid !== g.uid));
  },

  byBooking: (id: string) => GigStore.gigs.get().find((g) => g.bookingId === id),

  /** Accepted bookings become gigs; cancelled ones are marked cancelled. */
  sync(bookings: Booking[], me: string) {
    for (const b of bookings) {
      if (b.artistId !== me) continue;
      const existing = GigStore.byBooking(b.id);
      if (b.status === "accepted" && !existing) GigStore.upsert(gigFromBooking(b));
      else if (b.status === "cancelled" && existing && gigStatus(existing) !== "CANCELLED") GigStore.upsert({ ...existing, statusRaw: "CANCELLED" });
    }
  },

  /** A booked gig paid in full through Artist Sphere is marked paid. */
  markPaid(payments: Payment[], me: string) {
    const booked = new Set(payments.filter((p) => p.to === me && p.status === "succeeded" && p.bookingId).map((p) => p.bookingId));
    for (const id of booked) {
      const g = GigStore.byBooking(id);
      if (!g || g.paid) continue;
      if (PaymentList.paidCents(payments, id, me) >= PayMath.cents(g.pay)) {
        GigStore.upsert({ ...g, paid: true, paymentMethod: g.paymentMethod.trim() || "Artist Sphere" });
      }
    }
  },

  // MARK: Settings

  get homeName() { return prefs.get("homeName") ?? ""; },
  set homeName(v: string) { prefs.set("homeName", v); },
  get home(): [number, number] | null {
    const lat = Number(prefs.get("homeLat")), lon = Number(prefs.get("homeLon"));
    return prefs.get("homeLat") != null && Number.isFinite(lat) && Number.isFinite(lon) ? [lat, lon] : null;
  },
  set home(v: [number, number] | null) {
    prefs.set("homeLat", v ? String(v[0]) : null);
    prefs.set("homeLon", v ? String(v[1]) : null);
  },
  get rateOverride() { return Number(prefs.get("rateOverride")) || 0; },
  set rateOverride(v: number) { prefs.set("rateOverride", String(v || 0)); },
};

/**
 * Reminders (nothing leaves the computer): two hours before load-in, and noon the day after a gig
 * that's still marked owed. Times come from GigPlan.reminders. A browser can only remind while the
 * app is open (a tab or the installed app), so reminders that came due while it was closed show the
 * next time it opens.
 */
export const Reminders = {
  timers: [] as number[],

  get enabled() { return prefs.get("reminders") !== "0"; },
  set enabled(v: boolean) {
    prefs.set("reminders", v ? "1" : "0");
    Reminders.reschedule();
  },

  reschedule() {
    Reminders.timers.forEach((t) => clearTimeout(t));
    Reminders.timers = [];
    if (!Reminders.enabled) return;
    const now = Date.now();
    const fired = new Set(JSON.parse(prefs.get("remindersFired") ?? "[]") as string[]);
    const t = (ms: number) => new Date(ms).toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" });
    for (const g of GigStore.gigs.get()) {
      // Planned from a day ago, so ones missed while the app was closed still show (once).
      const plan = GigPlan.reminders(new Date(g.date), g.loadIn != null ? new Date(g.loadIn) : null, gigStatus(g), g.pay, g.paid, new Date(now - 86400_000));
      const items: [string, Date | null, string, string][] = [
        [`${g.uid}.dayof`, plan.dayOf, `${gigTitle(g)} today`,
          g.loadIn != null ? `Load-in at ${t(g.loadIn)}, on at ${t(g.date)}.` : `You're on at ${t(g.date)}.`],
        [`${g.uid}.pay`, plan.payChase, `Did ${gigTitle(g)} pay you?`, `${money(g.pay)} is still marked owed. Open the gig to mark it paid.`],
      ];
      for (const [id, at, title, body] of items) {
        if (!at || fired.has(id)) continue;
        const wait = at.getTime() - now;
        // A day-of reminder after the gig has started isn't useful any more.
        if (id.endsWith(".dayof") && now > g.date) continue;
        if (wait > 2 ** 31 - 1) continue;
        Reminders.timers.push(window.setTimeout(() => {
          fired.add(id);
          prefs.set("remindersFired", JSON.stringify([...fired].slice(-500)));
          void notifyLocal(title, body, id);
        }, Math.max(0, wait)));
      }
    }
  },
};
