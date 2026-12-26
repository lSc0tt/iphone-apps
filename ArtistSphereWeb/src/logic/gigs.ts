// The gig tracker: gigs, money and miles, kept on this computer. A port of GigBook/Gig.swift,
// Logic/GigMath.swift and Logic/GigPlan.swift (iPhone) and logic/Gigs.kt (Android).

import type { Booking, VenueProfile } from "./market";
import { bookingStatusLabel, byLabel, whereName } from "./market";

/** Whether a gig is happening. Only confirmed gigs count toward money totals and the tax export. */
export type GigStatus = "HOLD" | "CONFIRMED" | "CANCELLED";
export const GIG_STATUSES: GigStatus[] = ["HOLD", "CONFIRMED", "CANCELLED"];
export const gigStatusLabel: Record<GigStatus, string> = { HOLD: "Hold", CONFIRMED: "Confirmed", CANCELLED: "Cancelled" };
export const counts = (s: GigStatus) => s === "CONFIRMED";

/** One gig. Stored in the browser as JSON (GigStore). Times are epoch milliseconds, as on Android. */
export interface Gig {
  uid: string;
  date: number;
  venueName: string;
  venueAddress: string;
  latitude: number | null;
  longitude: number | null;
  pay: number;
  expenses: number;
  /** Miles driven (already doubled when it's a round trip). */
  miles: number;
  paid: boolean;
  setlist: string;
  notes: string;
  createdAt: number;
  /** A GigStatus name (stored as text so new statuses never break old data). */
  statusRaw: string;
  loadIn: number | null;
  /** Set length in minutes; 0 when not set. `date` is when the set starts. */
  setMinutes: number;
  contactName: string;
  contactPhone: string;
  contactEmail: string;
  paymentMethod: string;
  /** The marketplace booking this gig came from, or "" for gigs added by hand. */
  bookingId: string;
}

export function newGig(date = nextShowTime().getTime()): Gig {
  return {
    uid: crypto.randomUUID(), date, venueName: "", venueAddress: "", latitude: null, longitude: null, pay: 0, expenses: 0,
    miles: 0, paid: false, setlist: "", notes: "", createdAt: Date.now(), statusRaw: "CONFIRMED", loadIn: null,
    setMinutes: 0, contactName: "", contactPhone: "", contactEmail: "", paymentMethod: "", bookingId: "",
  };
}

export const gigStatus = (g: Gig): GigStatus => (GIG_STATUSES.includes(g.statusRaw as GigStatus) ? (g.statusRaw as GigStatus) : "CONFIRMED");
export const gigTitle = (g: Gig) => g.venueName || "Untitled gig";
export const hasPlace = (g: Gig) => g.latitude != null && g.longitude != null;

/** A gig filled in from an accepted booking. */
export function gigFromBooking(b: Booking): Gig {
  return {
    ...newGig(b.date.getTime()), bookingId: b.id,
    // A label's show: the room's name, and the label in brackets so the artist knows who booked it.
    venueName: byLabel(b) ? (whereName(b) ? `${whereName(b)} (${b.venueName})` : b.venueName) : b.venueName,
    venueAddress: b.venueAddress,
    latitude: b.venueLatitude, longitude: b.venueLongitude, pay: b.offer, loadIn: b.loadIn?.getTime() ?? null,
    setMinutes: b.setMinutes, contactName: b.venueContactName, contactPhone: b.venuePhone, contactEmail: b.venueEmail,
    notes: b.serviceName ? `Booked through Artist Sphere: ${b.serviceName}.` : "Booked through Artist Sphere.",
  };
}

/** Next Friday (or today if it's Friday) at 8 pm: a decent guess for a new gig. */
export function nextShowTime(now = new Date()): Date {
  const d = new Date(now);
  d.setHours(20, 0, 0, 0);
  d.setDate(d.getDate() + ((5 - d.getDay() + 7) % 7));
  return d;
}

export interface GigTotals {
  count: number;
  income: number;
  received: number;
  owed: number;
  expenses: number;
  miles: number;
  mileageDeduction: number;
  /** Income minus expenses minus the mileage deduction. */
  net: number;
}

export const MileageRate = {
  /** IRS business standard mileage rates, USD per mile, from the day each started. Add each new year's here. */
  irsTable: [[20230101, 0.655], [20240101, 0.67], [20250101, 0.70], [20260101, 0.725], [20260701, 0.76]] as [number, number][],

  irs(date: Date): number {
    const key = date.getFullYear() * 10000 + (date.getMonth() + 1) * 100 + date.getDate();
    let rate = MileageRate.irsTable[0][1];
    for (const [from, r] of MileageRate.irsTable) if (from <= key) rate = r;
    return rate;
  },

  /** The user's own rate when set, otherwise the IRS rate for that day. */
  rate: (date: Date, override: number | null) => (override != null && override > 0 ? override : MileageRate.irs(date)),
};

export const GigMath = {
  totals(gigs: Gig[], rateOverride: number | null = null): GigTotals {
    const t = { count: 0, income: 0, received: 0, owed: 0, expenses: 0, miles: 0, mileageDeduction: 0, net: 0 };
    for (const g of gigs) {
      if (!counts(gigStatus(g))) continue;
      t.count += 1;
      t.income += g.pay;
      if (g.paid) t.received += g.pay;
      else t.owed += g.pay;
      t.expenses += g.expenses;
      t.miles += g.miles;
      t.mileageDeduction += g.miles * MileageRate.rate(new Date(g.date), rateOverride);
    }
    t.net = t.income - t.expenses - t.mileageDeduction;
    return t;
  },

  /** A spreadsheet of the confirmed gigs, oldest first, with a totals row. */
  csv(all: Gig[], rateOverride: number | null = null): string {
    const gigs = all.filter((g) => counts(gigStatus(g))).sort((a, b) => a.date - b.date);
    const m = (v: number) => v.toFixed(2);
    const day = (ms: number) => {
      const d = new Date(ms);
      return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
    };
    const rows: string[][] = [["Date", "Venue", "Address", "Pay", "Paid", "Expenses", "Miles", "Rate per mile", "Mileage deduction", "Notes"]];
    for (const g of gigs) {
      const rate = MileageRate.rate(new Date(g.date), rateOverride);
      rows.push([day(g.date), g.venueName, g.venueAddress, m(g.pay), g.paid ? "Yes" : "No", m(g.expenses), g.miles.toFixed(1),
        rate.toFixed(3), m(g.miles * rate), g.notes]);
    }
    const t = GigMath.totals(gigs, rateOverride);
    rows.push(["Total", `${t.count} gigs`, "", m(t.income), "", m(t.expenses), t.miles.toFixed(1), "", m(t.mileageDeduction), `Net ${m(t.net)}`]);
    return rows.map((r) => r.map(csvField).join(",")).join("\r\n") + "\r\n";
  },
};

export function csvField(s: string): string {
  // Quote fields with commas, quotes or line breaks; and neutralize spreadsheet formulas.
  let v = s;
  if (v && "=+-@".includes(v[0]) && !Number.isFinite(Number(v))) v = "'" + v;
  if (!/[,"\n\r]/.test(v)) return v;
  return '"' + v.replace(/"/g, '""') + '"';
}

/** When to remind: before the gig, and the day after if it still isn't paid. */
export interface ReminderPlan {
  dayOf: Date | null;
  payChase: Date | null;
}

export const GigPlan = {
  /** How far ahead of load-in (or the set, when there's no load-in) the day-of reminder goes off. */
  DAY_OF_LEAD_MS: 2 * 3600_000,

  reminders(start: Date, loadIn: Date | null, status: GigStatus, pay: number, paid: boolean, now: Date): ReminderPlan {
    if (status !== "CONFIRMED") return { dayOf: null, payChase: null };
    const first = Math.min((loadIn ?? start).getTime(), start.getTime());
    const dayOf = first - GigPlan.DAY_OF_LEAD_MS > now.getTime() ? new Date(first - GigPlan.DAY_OF_LEAD_MS) : null;
    const noon = new Date(start);
    noon.setDate(noon.getDate() + 1);
    noon.setHours(12, 0, 0, 0);
    const payChase = pay > 0 && !paid && noon > now ? noon : null;
    return { dayOf, payChase };
  },

  /**
   * Show day: from 6 hours before load-in (or the set) until the set should be over, plus an hour
   * to pack up. A set with no length is given 3 hours.
   */
  isShowDay(start: Date, loadIn: Date | null, setMinutes: number, status: GigStatus, now: Date): boolean {
    if (status !== "CONFIRMED") return false;
    const from = Math.min((loadIn ?? start).getTime(), start.getTime()) - 6 * 3600_000;
    const until = start.getTime() + ((setMinutes > 0 ? setMinutes : 180) * 60 + 3600) * 1000;
    return now.getTime() >= from && now.getTime() <= until;
  },

  /** "Load-in in 1 h 20 min", "Set in 45 min", "On stage now", "Set's over". */
  countdown(start: Date, loadIn: Date | null, setMinutes: number, now: Date): string {
    const until = (d: Date) => GigPlan.setLength(Math.max(1, Math.ceil((d.getTime() - now.getTime()) / 60_000)));
    if (loadIn && loadIn > now) return `Load-in in ${until(loadIn)}`;
    if (start > now) return `Set in ${until(start)}`;
    const end = start.getTime() + (setMinutes > 0 ? setMinutes : 180) * 60_000;
    return now.getTime() < end ? "On stage now" : "Set's over";
  },

  /** A Google Maps driving-directions link to the venue, or null with nowhere to go. */
  directionsURL(address: string, latitude: number | null, longitude: number | null): string | null {
    const dest = latitude != null && longitude != null ? `${latitude},${longitude}` : address.trim();
    if (!dest) return null;
    return "https://www.google.com/maps/dir/?api=1&travelmode=driving&destination=" + encodeURIComponent(dest);
  },

  /** "45 min", "2 h", "1 h 30 min". */
  setLength(minutes: number): string {
    const h = Math.floor(minutes / 60), m = minutes % 60;
    if (h === 0) return `${m} min`;
    return m === 0 ? `${h} h` : `${h} h ${m} min`;
  },

  /** Plain text for bandmates: where, when and who to ask for. Pay is left out on purpose. */
  daySheet(g: Gig): string {
    const start = new Date(g.date);
    const day = start.toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric", year: "numeric" });
    const t = (d: Date) => d.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" });
    const lines = [g.venueName || "Gig", day];
    if (g.venueAddress) lines.push(g.venueAddress);
    if (g.loadIn != null) lines.push(`Load-in ${t(new Date(g.loadIn))}`);
    lines.push(g.setMinutes > 0
      ? `Set ${t(start)}-${t(new Date(g.date + g.setMinutes * 60_000))} (${GigPlan.setLength(g.setMinutes)})`
      : `Set ${t(start)}`);
    const contact = [g.contactName, g.contactPhone, g.contactEmail].map((s) => s.trim()).filter(Boolean);
    if (contact.length) lines.push("Contact: " + contact.join(" · "));
    for (const [title, body] of [["Setlist", g.setlist], ["Notes", g.notes]]) {
      const b = body.trim();
      if (b) lines.push("", title, b);
    }
    return lines.join("\n").replace(/ /g, " ");
  },

  /** A tel: or sms: link from a typed phone number, or null if it isn't one. */
  phoneURL(s: string, scheme = "tel"): string | null {
    const digits = s.replace(/[^0-9]/g, "");
    if (digits.length < 3) return null;
    return `${scheme}:${s.trim().startsWith("+") ? "+" : ""}${digits}`;
  },

  /** A mailto: link, or null if it doesn't look like an email address. */
  emailURL(s: string): string | null {
    const t = s.trim();
    if (!t.includes("@") || /\s/.test(t)) return null;
    return `mailto:${t}`;
  },
};

/** What the venue provides, from its profile, for the gig agreement. */
export interface Room {
  stage: string;
  soundSystem: string;
  backline: string;
  capacity: number;
}
export const roomOf = (v: VenueProfile): Room => ({ stage: v.stage, soundSystem: v.soundSystem, backline: v.backline, capacity: v.capacity });

/** Label and value pairs, empty ones left out. */
export function roomLines(r: Room): [string, string][] {
  const out = ([["Stage", r.stage], ["Sound", r.soundSystem], ["Backline", r.backline]] as [string, string][])
    .map(([k, v]): [string, string] => [k, v.trim()]).filter(([, v]) => v !== "");
  if (r.capacity > 0) out.push(["Capacity", String(r.capacity)]);
  return out;
}

/**
 * The gig agreement: everything both sides agreed to, written out so it can be read, saved and
 * shared. It states only what the app actually holds and enforces; it invents no extra terms.
 */
export function agreementText(b: Booking, room: Room | null, money: (v: number) => string,
  locale?: string, timeZone?: string): string {
  const day = (d: Date) => d.toLocaleDateString(locale, { weekday: "long", month: "long", day: "numeric", year: "numeric", timeZone });
  const t = (d: Date) => d.toLocaleTimeString(locale, { hour: "numeric", minute: "2-digit", timeZone });
  const label = byLabel(b);
  const headline = label ? `${b.artistName} for ${b.venueName}` + (whereName(b) ? ` at ${whereName(b)}` : "") : `${b.artistName} at ${b.venueName}`;
  const lines = ["GIG AGREEMENT", headline, ""];
  lines.push(`Date: ${day(b.date)}`);
  const place = [label ? whereName(b) : "", b.venueAddress.trim()].filter(Boolean).join(", ");
  if (place) lines.push(`Where: ${place}`);
  if (b.loadIn) lines.push(`Load-in: ${t(b.loadIn)}`);
  if (b.setMinutes > 0) {
    const end = new Date(b.date.getTime() + b.setMinutes * 60_000);
    lines.push(`Set: ${t(b.date)}-${t(end)} (${GigPlan.setLength(b.setMinutes)})`);
  } else {
    lines.push(`Set starts: ${t(b.date)}`);
  }
  if (b.serviceName.trim()) lines.push(`Service: ${b.serviceName.trim()}`);
  lines.push(`Pay: ${money(b.offer)}, paid by ${b.venueName} through Artist Sphere. ${b.artistName} keeps the full amount; ${label ? "the label" : "the venue"} covers the service fee.`);
  const rl = room ? roomLines(room) : [];
  if (rl.length) lines.push("", "The venue provides", ...rl.map(([k, v]) => `${k}: ${v}`));
  const contact = [b.venueContactName, b.venuePhone, b.venueEmail].map((s) => s.trim()).filter(Boolean);
  if (contact.length) lines.push("", (label ? "Label contact: " : "Venue contact: ") + contact.join(" · "));
  lines.push("", "Changes: only by a counter offer in Artist Sphere that the other side agrees to.",
    "Cancelling: either side can cancel in Artist Sphere before the show, and says why in a message.",
    "", `Status: ${bookingStatusLabel[b.status]}, last updated ${day(b.updatedAt)}.`);
  return lines.join("\n").replace(/ /g, " ");
}
