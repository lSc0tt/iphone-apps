// The same numbers as CoreTests (iPhone), the Android unit tests and firebase/functions/test:
// if one of these changes, the fee math or a rule has drifted from the other apps or the server.

import { describe, expect, it } from "vitest";
import { PayMath, PayRules, PaymentList, payPeople, payoutStage, type Payment } from "../src/logic/payments";
import { BookingRules, Links, filterArtists, hasProfile, newArtist, preparedArtist, profileCollection, roleOf, searchKey, type Booking } from "../src/logic/market";
import { Feed, Tagging, canReview, newPost, postProblems, preparedPost, placeLabel } from "../src/logic/social";
import { TicketCode, canBuyTickets, cartFit, cartMaximum, cartSet, newEvent, newTier, priceLabel, scanResultOf, eventProblems } from "../src/logic/tickets";
import { GigMath, GigPlan, MileageRate, csvField, newGig } from "../src/logic/gigs";
import { activityDocId, chatDocId, chatIsUnread, type Chat } from "../src/logic/connect";
import { milesBetween, searchRadiusMiles, withoutListed, wrapLon } from "../src/logic/maps";

describe("Maps (same as Android's MapsTest)", () => {
  it("miles between", () => {
    // Nashville to Knoxville, as the crow flies.
    expect(milesBetween([36.1627, -86.7816], [35.9606, -83.9207])).toBeCloseTo(160.3, 0);
    expect(milesBetween([10, 10], [10, 10])).toBe(0);
  });
  it("search radius stays within the server's limits", () => {
    expect(searchRadiusMiles([36.16, -86.78], 36.2, -86.73)).toBeCloseTo(2.8, 1);
    expect(searchRadiusMiles([36.16, -86.78], 36.1601, -86.7799)).toBe(0.5);
    expect(searchRadiusMiles([36.16, -86.78], 40, -80)).toBe(30);
  });
  it("wraps longitudes", () => {
    expect(wrapLon(190)).toBe(-170);
    expect(wrapLon(-190)).toBe(170);
    expect(wrapLon(-86.78)).toBeCloseTo(-86.78);
  });
  it("leaves out Google places that are already Artist Sphere venues", () => {
    const venues = [{ name: "The Basement East", latitude: 36.1785, longitude: -86.7548 }, { name: "No pin", latitude: null, longitude: null }];
    const google = [
      { name: "Basement East", latitude: 36.1786, longitude: -86.7549 },
      { name: "Basement East", latitude: 36.3, longitude: -86.7549 }, // Same name, far away: a different place.
      { name: "Ryman Auditorium", latitude: 36.1613, longitude: -86.7785 },
    ];
    expect(withoutListed(google, venues).map((p) => p.latitude)).toEqual([36.3, 36.1613]);
  });
});

describe("PayMath (same as functions/test/quote.test.js)", () => {
  it("card quotes", () => {
    expect(PayMath.quote(20000)).toEqual({ amount: 20000, platform: 580, fee: 1226, total: 21226 });
    expect(PayMath.quote(100)).toEqual({ amount: 100, platform: 3, fee: 37, total: 137 });
    expect(PayMath.quote(258600).platform).toBe(7499);
    expect(PayMath.quote(1000000)).toEqual({ amount: 1000000, platform: 7500, fee: 37622, total: 1037622 });
  });
  it("bank quotes", () => {
    expect(PayMath.bankQuote(20000)).toEqual({ amount: 20000, platform: 580, fee: 746, total: 20746 });
    expect(PayMath.bankQuote(1000000)).toEqual({ amount: 1000000, platform: 7500, fee: 8000, total: 1008000 });
    expect(PayMath.bankQuote(5000000)).toEqual({ amount: 5000000, platform: 25000, fee: 25500, total: 5025500 });
  });
  it("ticket quotes", () => {
    expect(PayMath.ticketQuote(2000, 1)).toEqual({ amount: 2000, platform: 199, fee: 296, total: 2296 });
    expect(PayMath.ticketQuote(4000, 2)).toEqual({ amount: 4000, platform: 398, fee: 561, total: 4561 });
    expect(PayMath.ticketQuote(9000, 3).platform).toBe(747);
  });
  it("limits", () => {
    expect(PayMath.problem(99)).toMatch(/smallest/);
    expect(PayMath.problem(1_000_001, "card")).toMatch(/bank account/);
    expect(PayMath.problem(1_000_001, "bank")).toBeNull();
    expect(PayMath.problem(5_000_001, "bank")).toMatch(/largest/);
    expect(PayMath.format(21226)).toBe("$212.26");
  });
});

describe("Payments", () => {
  const p = (o: Partial<Payment>): Payment => ({
    id: "pi_1", from: "a", to: "b", fromName: "A", toName: "B", fromRole: "venue", toRole: "artist", participants: ["a", "b"],
    amount: 1000, fee: 0, total: 0, currency: "usd", method: "card", note: "", bookingId: "", status: "succeeded",
    createdAt: new Date(), updatedAt: new Date(), ...o,
  });
  it("hides old unfinished payments and others' card failures", () => {
    const old = p({ id: "1", status: "pending", createdAt: new Date(Date.now() - 2 * 3600_000) });
    const fresh = p({ id: "2", status: "pending" });
    const failedCard = p({ id: "3", status: "failed" });
    expect(PaymentList.visible([old, fresh, failedCard], "a", new Set()).map((x) => x.id)).toEqual(["2", "3"]);
    expect(PaymentList.visible([fresh, failedCard], "b", new Set())).toEqual([]);
  });
  it("adds up a booking", () => {
    const list = [p({ bookingId: "bk", amount: 5000 }), p({ bookingId: "bk", amount: 2500 }), p({ bookingId: "bk", status: "failed" })];
    expect(PaymentList.paidCents(list, "bk", "b")).toBe(7500);
  });
  it("payout stages", () => {
    expect(payoutStage(null)).toBe("none");
    expect(payoutStage({ accountId: "acct", ready: false, detailsSubmitted: true })).toBe("unfinished");
    expect(payoutStage({ accountId: "acct", ready: true, detailsSubmitted: true })).toBe("ready");
  });
});

const booking = (o: Partial<Booking> = {}): Booking => ({
  id: "b1", venueId: "v", artistId: "a", venueName: "Flash", artistName: "DJ Lo", venueAddress: "", venueLatitude: null,
  venueLongitude: null, venueContactName: "", venuePhone: "", venueEmail: "", serviceName: "", date: new Date(Date.now() + 86400_000),
  loadIn: null, setMinutes: 60, offer: 300, status: "pending", lastBy: "v", createdAt: new Date(), updatedAt: new Date(), ...o,
});

describe("Market", () => {
  it("venues book or agree instead of accepting; only venues buy tickets", () => {
    const pitch = booking({ lastBy: "a" });
    expect(BookingRules.label("accept", pitch, "v", "$300")).toBe("Book DJ Lo");
    expect(BookingRules.label("accept", booking({ lastBy: "a", status: "countered" }), "v", "$300")).toBe("Agree to $300");
    expect(BookingRules.label("accept", booking(), "a", "$300")).toBe("Accept");
    expect(BookingRules.label("decline", pitch, "v", "$300")).toBe("Decline");
    expect(canBuyTickets("venue")).toBe(true);
    expect(canBuyTickets("fan")).toBe(true);
    expect(canBuyTickets("artist")).toBe(false);
  });

  it("fans have no profile; only venues pay, and only artists get paid", () => {
    expect(roleOf("fan")).toBe("fan");
    expect(hasProfile("fan")).toBe(false);
    expect(profileCollection("fan")).toBe(null);
    expect(PayRules.canPay("venue")).toBe(true);
    expect(PayRules.canPay("artist")).toBe(false);
    expect(PayRules.canPay("fan")).toBe(false);
    const b = booking({ lastBy: "a" });
    expect(payPeople([b], [], "a", "artist", new Set())).toEqual([]);
    expect(payPeople([b], [], "v", "venue", new Set()).map((p) => p.uid)).toEqual(["a"]);
  });

  it("booking rules", () => {
    expect(BookingRules.actions(booking(), "v")).toEqual(["cancel"]);
    expect(BookingRules.actions(booking(), "a")).toEqual(["accept", "counter", "decline"]);
    expect(BookingRules.actions(booking(), "x")).toEqual([]);
    expect(BookingRules.actions(booking({ status: "accepted", date: new Date(Date.now() - 1000) }), "a")).toEqual([]);
    expect(canReview(booking({ status: "accepted", date: new Date(Date.now() - 1000) }), "a")).toBe(true);
  });
  it("links", () => {
    expect(Links.instagram("@djlo")).toBe("https://instagram.com/djlo");
    expect(Links.url("soundcloud.com/x")).toBe("https://soundcloud.com/x");
    expect(Links.url("not a link")).toBeNull();
    expect(Links.url("nodot")).toBeNull();
  });
  it("search keys and artist search", () => {
    expect(searchKey(" Café ")).toBe("cafe");
    const a = { ...newArtist(), id: "1", name: "DJ Lo", city: "Washington", genres: ["House"], updatedAt: new Date(1) };
    const b = { ...newArtist(), id: "2", name: "Band B", city: "Baltimore", genres: ["Rock"], updatedAt: new Date(2) };
    expect(filterArtists([a, b], { city: "washington" }).map((x) => x.id)).toEqual(["1", "2"]);
    expect(filterArtists([a, b], { text: "house" }).map((x) => x.id)).toEqual(["1"]);
  });
  it("min price", () => {
    const a = { ...newArtist(), services: [{ id: "s", name: "Set", minutes: 60, price: 300, details: "" }, { id: "t", name: "Free", minutes: 0, price: 0, details: "" }] };
    expect(preparedArtist(a, "u").minPrice).toBe(300);
  });
});

describe("Social", () => {
  it("post problems and preparing", () => {
    const p = { ...newPost("artist"), authorId: "me" };
    expect(postProblems(p)).toEqual(["Write something, or add a link, a photo or a video."]);
    expect(postProblems({ ...p, kind: "opening" })[0]).toMatch(/Artists post open dates/);
    const tags = [{ uid: "me", role: "artist" as const, name: "Me", photoURL: "" }, { uid: "x", role: "venue" as const, name: "Flash", photoURL: "" }];
    const prepared = preparedPost({ ...p, text: " hi ", tags, link: "example.com" });
    expect(prepared.tagged).toEqual(["x"]);
    expect(prepared.link).toBe("https://example.com");
    expect(prepared.text).toBe("hi");
  });
  it("places", () => {
    expect(placeLabel({ name: "Flash", address: "", city: "Washington", latitude: 1, longitude: 1 })).toBe("Flash · Washington");
    expect(placeLabel({ name: "Washington Hall", address: "", city: "Washington", latitude: 1, longitude: 1 })).toBe("Washington Hall");
  });
  it("feed merge and chunks", () => {
    const p = (id: string, t: number) => ({ ...newPost("artist"), id, createdAt: new Date(t) });
    expect(Feed.merge([[p("a", 1), p("b", 3)], [p("a", 1), p("c", 2)]]).map((x) => x.id)).toEqual(["b", "c", "a"]);
    expect(Feed.chunks([...Array(61).keys()]).map((c) => c.length)).toEqual([30, 30, 1]);
  });
  it("tagging is capped", () => {
    const tags = [...Array(10).keys()].map((i) => ({ uid: `${i}`, role: "artist" as const, name: `${i}`, photoURL: "" }));
    expect(Tagging.toggle({ uid: "new", role: "artist", name: "N", photoURL: "" }, tags)).toBeNull();
    expect(Tagging.toggle(tags[0], tags)?.length).toBe(9);
  });
});

describe("Connect", () => {
  it("ids and unread", () => {
    expect(chatDocId("b", "a")).toBe("a_b");
    expect(activityDocId("like", "me", "you", "p1")).toBe("like_p1_me");
    const c: Chat = { id: "a_b", members: ["a", "b"], names: {}, photos: {}, roles: {}, lastText: "hi", lastFrom: "b", lastAt: new Date(2000), read: { a: new Date(1000) } };
    expect(chatIsUnread(c, "a")).toBe(true);
    expect(chatIsUnread({ ...c, read: { a: new Date(3000) } }, "a")).toBe(false);
  });
});

describe("Tickets", () => {
  it("QR codes", () => {
    const code = "0123456789abcdef0123456789abcdef";
    expect(TicketCode.parse(TicketCode.make("ev_1", code))).toEqual(["ev_1", code]);
    expect(TicketCode.parse("ASTIX1:ev:short")).toBeNull();
    expect(TicketCode.parse("nope")).toBeNull();
  });
  it("cart limits and prices", () => {
    const e = { ...newEvent(), tiers: [{ ...newTier("GA", 2000), id: "ga", capacity: 5 }, { ...newTier("VIP", 5000), id: "vip", capacity: 100 }], sold: { ga: 3 } };
    let cart = cartSet({}, e.tiers[0], 9, e);
    expect(cart).toEqual({ ga: 2 });
    cart = cartSet(cart, e.tiers[1], 20, e);
    expect(cart.vip).toBe(8);
    expect(cartMaximum(cart, e.tiers[1], e)).toBe(8);
    expect(cartFit(cart, { ...e, sold: { ga: 5 } })).toEqual({ vip: 8 });
    expect(priceLabel(e)).toBe("From $22.96 incl. fees");
  });
  it("event problems and scans", () => {
    expect(eventProblems({ ...newEvent(), title: "" })).toContain("Give the event a name.");
    expect(scanResultOf({ result: "ok", tierName: "GA", holderName: "Sam", n: 2, of: 3 })).toEqual({ kind: "admit", tier: "GA", name: "Sam", n: 2, of: 3 });
  });
});

describe("Gigs", () => {
  it("mileage rates", () => {
    expect(MileageRate.irs(new Date(2025, 5, 1))).toBe(0.7);
    expect(MileageRate.irs(new Date(2026, 6, 1))).toBe(0.76);
    expect(MileageRate.rate(new Date(2026, 0, 1), 0.5)).toBe(0.5);
  });
  it("totals skip holds and cancelled gigs", () => {
    const d = new Date(2025, 2, 1).getTime();
    const gigs = [
      { ...newGig(d), pay: 300, paid: true, miles: 10, expenses: 20 },
      { ...newGig(d), pay: 200, miles: 10 },
      { ...newGig(d), pay: 999, statusRaw: "HOLD" },
    ];
    const t = GigMath.totals(gigs);
    expect(t.count).toBe(2);
    expect(t.received).toBe(300);
    expect(t.owed).toBe(200);
    expect(t.mileageDeduction).toBeCloseTo(14);
    expect(t.net).toBeCloseTo(500 - 20 - 14);
  });
  it("csv escapes formulas and quotes", () => {
    expect(csvField("=SUM(A1)")).toBe("'=SUM(A1)");
    expect(csvField("-5")).toBe("-5");
    expect(csvField('a "b", c')).toBe('"a ""b"", c"');
    expect(GigMath.csv([]).split("\r\n")[0]).toMatch(/^Date,Venue/);
  });
  it("reminders and set lengths", () => {
    const now = new Date(2026, 0, 1, 12);
    const start = new Date(2026, 0, 2, 21);
    const plan = GigPlan.reminders(start, new Date(2026, 0, 2, 19), "CONFIRMED", 300, false, now);
    expect(plan.dayOf).toEqual(new Date(2026, 0, 2, 17));
    expect(plan.payChase).toEqual(new Date(2026, 0, 3, 12));
    expect(GigPlan.reminders(start, null, "HOLD", 300, false, now)).toEqual({ dayOf: null, payChase: null });
    expect(GigPlan.setLength(90)).toBe("1 h 30 min");
    expect(GigPlan.phoneURL("+1 (202) 555-0100")).toBe("tel:+12025550100");
  });
});

describe("Map index (same as the iPhone MapIndex)", () => {
  it("shows an unclaimed page as its Google place, by name within about 1 km, or by its own place id", async () => {
    const { mapIndex } = await import("../src/logic/maps");
    const places = [
      { id: "g1", name: "Schubas Tavern", latitude: 41.9420, longitude: -87.6640 },
      { id: "g2", name: "Some Other Bar", latitude: 41.9000, longitude: -87.6500 },
      { id: "g3", name: "Claimed Club", latitude: 41.8800, longitude: -87.6300 },
    ];
    const venues = [
      // ~300 m off Google's spot, the way address lookups often are.
      { id: "v1", name: "Schubas Tavern", latitude: 41.9393, longitude: -87.6637, unclaimed: true },
      { id: "v2", name: "Renamed Place", latitude: 41.7, longitude: -87.7, unclaimed: true, googlePlaceId: "g2" },
      { id: "v3", name: "Claimed Club", latitude: 41.8801, longitude: -87.6301 },
      { id: "v4", name: "Nowhere Lounge", latitude: 41.6, longitude: -87.6, unclaimed: true },
    ];
    const ix = mapIndex(venues, places);
    expect(ix.twin.get("v1")?.id).toBe("g1");
    expect(ix.twin.get("v2")?.id).toBe("g2");
    expect(ix.pinned.map((v) => v.id)).toEqual(["v3", "v4"]);
    // The claimed club's Google twin isn't drawn twice; the unclaimed ones show as their Google pins.
    expect(ix.unlisted.map((p) => p.id)).toEqual(["g1", "g2"]);
  });
});
