// `npm test` from firebase/functions. The ticket rules that keep orders honest: prices, limits,
// sold-out tiers, and what a host can't change once tickets have sold. TicketsTests.swift checks
// the same limits on the app side.
const test = require("node:test");
const assert = require("node:assert");
const { Timestamp } = require("firebase-admin/firestore");
const { cleanEvent, priceOrder, available, shift, publicEvent, qrText, MAX_PER_ORDER } = require("../tickets");
const { ticketQuote } = require("../common");

const now = Date.UTC(2026, 11, 7, 12);
const day = 86400000;

const draft = (over = {}) => ({
  title: "  Friday Night Live  ",
  details: "Doors at 8",
  startsAt: now + 10 * day,
  timeZone: "America/Chicago",
  place: { name: "Flash", address: "645 Florida Ave NW", city: "Washington", latitude: 38.9, longitude: -77.02 },
  tiers: [
    { id: "ga", name: "General admission", price: 2000, capacity: 100, details: "" },
    { id: "vip", name: "VIP", price: 5000, capacity: 10, details: "Balcony" },
  ],
  status: "onSale",
  ...over,
});

const saved = (over = {}) => ({ ...cleanEvent(draft(), null, now), startsAt: Timestamp.fromMillis(now + 10 * day), sold: {}, held: {}, ...over });

test("a good event is cleaned up and kept", () => {
  const e = cleanEvent(draft(), null, now);
  assert.strictEqual(e.title, "Friday Night Live");
  assert.strictEqual(e.tiers.length, 2);
  assert.strictEqual(e.timeZone, "America/Chicago");
  assert.strictEqual(e.status, "onSale");
});

test("bad events are refused with a reason", () => {
  const refuse = (over, re) => assert.throws(() => cleanEvent(draft(over), null, now), re);
  refuse({ title: "  " }, /name/);
  refuse({ startsAt: now - day }, /future/);
  refuse({ startsAt: now + 800 * day }, /two years/);
  refuse({ place: { name: "Nowhere", latitude: 0, longitude: 0 } }, /Apple Maps/);
  refuse({ tiers: [] }, /at least one/);
  refuse({ tiers: [{ id: "a", name: "GA", price: 99, capacity: 5 }] }, /\$1\.00/);
  refuse({ tiers: [{ id: "a", name: "GA", price: 100001, capacity: 5 }] }, /\$1000\.00/);
  refuse({ tiers: [{ id: "a", name: "GA", price: 1000, capacity: 0 }] }, /how many/);
  refuse({ tiers: [{ id: "a", name: "GA", price: 1000.5, capacity: 5 }] }, /\$1\.00/);
  refuse({ tiers: [{ id: "a-b", name: "GA", price: 1000, capacity: 5 }] }, /wrong/);
  refuse({ tiers: [{ id: "a", name: "A", price: 1000, capacity: 5 }, { id: "a", name: "B", price: 1000, capacity: 5 }] }, /wrong/);
});

test("an unknown time zone falls back instead of breaking", () => {
  assert.strictEqual(cleanEvent(draft({ timeZone: "Mars/Olympus" }), null, now).timeZone, "America/New_York");
});

test("a past event can still be edited if its date doesn't move", () => {
  const old = saved({ startsAt: Timestamp.fromMillis(now - day) });
  assert.doesNotThrow(() => cleanEvent(draft({ startsAt: now - day, title: "New name" }), old, now));
  assert.throws(() => cleanEvent(draft({ startsAt: now - 2 * day }), old, now), /future/);
});

test("tiers with sales stay, with at least what's gone", () => {
  const old = saved({ sold: { vip: 6 }, held: { vip: 2 } });
  const onlyGa = draft({ tiers: [draft().tiers[0]] });
  assert.throws(() => cleanEvent(onlyGa, old, now), /can't be removed/);
  const tooFew = draft({ tiers: [draft().tiers[0], { ...draft().tiers[1], capacity: 7 }] });
  assert.throws(() => cleanEvent(tooFew, old, now), /at least 8/);
  const ok = draft({ tiers: [draft().tiers[0], { ...draft().tiers[1], capacity: 8, price: 6000 }] });
  assert.doesNotThrow(() => cleanEvent(ok, old, now));
  // A tier nobody bought can go.
  assert.doesNotThrow(() => cleanEvent(draft({ tiers: [draft().tiers[1]] }), old, now));
});

test("what's left counts sold and held tickets", () => {
  const e = saved({ sold: { ga: 90 }, held: { ga: 7 } });
  assert.strictEqual(available(e, "ga"), 3);
  assert.strictEqual(available(e, "vip"), 10);
  assert.strictEqual(available(e, "nope"), 0);
  assert.strictEqual(available(saved({ sold: { ga: 120 } }), "ga"), 0);
});

test("orders are priced so the host gets the full ticket price", () => {
  // A tier left at 0 is skipped.
  const o = priceOrder(saved(), [{ tierId: "ga", qty: 2 }, { tierId: "vip", qty: 1 }, { tierId: "other", qty: 0 }]);
  assert.strictEqual(o.subtotal, 9000);
  assert.strictEqual(o.count, 3);
  assert.deepStrictEqual({ amount: o.subtotal, platform: o.platform, fee: o.fee, total: o.total }, ticketQuote(9000, 3));
  assert.strictEqual(o.platform, 747, "Artist Sphere: 5% of $90 + 99¢ × 3");
  assert.deepStrictEqual(o.lines.map((l) => [l.tierId, l.qty, l.price]), [["ga", 2, 2000], ["vip", 1, 5000]]);
});

test("orders can't oversell, repeat a tier or go over the limit", () => {
  const e = saved({ sold: { vip: 9 } });
  assert.throws(() => priceOrder(e, [{ tierId: "vip", qty: 2 }]), /Only 1 VIP left/);
  assert.throws(() => priceOrder(saved({ sold: { vip: 10 } }), [{ tierId: "vip", qty: 1 }]), /sold out/);
  assert.throws(() => priceOrder(e, [{ tierId: "ga", qty: 1 }, { tierId: "ga", qty: 1 }]), /Pick/);
  assert.throws(() => priceOrder(saved(), [{ tierId: "ga", qty: MAX_PER_ORDER }, { tierId: "vip", qty: 1 }]), /Up to 10/);
  assert.throws(() => priceOrder(saved(), [{ tierId: "ga", qty: 0 }]), /Pick/);
  assert.throws(() => priceOrder(saved(), [{ tierId: "ga", qty: -1 }]), /Pick/);
  assert.throws(() => priceOrder(saved(), [{ tierId: "ga", qty: 1.5 }]), /Pick/);
  assert.throws(() => priceOrder(saved(), []), /Pick/);
  assert.throws(() => priceOrder(saved(), [{ tierId: "gone", qty: 1 }]), /Reload/);
});

test("holds move to sold, and back", () => {
  const lines = [{ tierId: "ga", qty: 2 }, { tierId: "vip", qty: 1 }];
  const e = saved({ sold: { ga: 5 }, held: {} });
  const held = shift(e, lines, null, "held");
  assert.deepStrictEqual(held, { held: { ga: 2, vip: 1 }, sold: { ga: 5 } });
  const paid = shift({ ...e, ...held }, lines, "held", "sold");
  assert.deepStrictEqual(paid, { held: { ga: 0, vip: 0 }, sold: { ga: 7, vip: 1 } });
  const refunded = shift({ ...e, ...paid }, lines, "sold", null);
  assert.deepStrictEqual(refunded.sold, { ga: 5, vip: 0 });
  // Never below zero, even if a message arrives twice.
  assert.deepStrictEqual(shift({ ...e, ...refunded }, lines, "sold", null).sold, { ga: 3, vip: 0 });
});

test("the website sees what's left, not who bought", () => {
  const p = publicEvent("ev1", { ...saved({ sold: { ga: 100 } }), hostId: "secret-uid", hostName: "Flash" }, now);
  assert.strictEqual(p.hostId, undefined);
  assert.strictEqual(p.sold, undefined);
  assert.deepStrictEqual(p.tiers.map((t) => t.left), [0, 10]);
  assert.deepStrictEqual(p.tiers.map((t) => t.allIn), [2296, 5540], "prices shown with every fee");
  assert.strictEqual(p.status, "onSale");
  assert.strictEqual(publicEvent("ev1", saved(), now + 11 * day).status, "past");
});

test("QR codes carry the event and the ticket's secret", () => {
  assert.strictEqual(qrText("ev1", "0123456789abcdef0123456789abcdef"), "ASTIX1:ev1:0123456789abcdef0123456789abcdef");
});
