// `npm test` from firebase/functions. The same cases as PaymentsTests.swift, so the server's fee
// math can't drift from what the app shows.
const test = require("node:test");
const assert = require("node:assert");
const { quote } = require("../payments");
const { ticketQuote, bankQuote } = require("../common");

const stripeFee = (total) => Math.round(total * 0.029) + 30;

test("matches the app", () => {
  assert.deepStrictEqual(quote(20000), { amount: 20000, platform: 580, fee: 1226, total: 21226 });
  assert.deepStrictEqual(quote(100), { amount: 100, platform: 3, fee: 37, total: 137 });
});

test("Artist Sphere's cut on Pay stops at $75", () => {
  assert.strictEqual(quote(258600).platform, 7499);
  assert.deepStrictEqual(quote(1000000), { amount: 1000000, platform: 7500, fee: 37622, total: 1037622 });
  // Even the biggest payment covers Stripe's payout fee (0.25% + 25¢) and the $2 monthly account fee.
  assert.ok(quote(1000000).platform > 1000000 / 400 + 25 + 200);
});

const achFee = (total) => Math.min(Math.round(total * 0.008), 500);

test("bank payments: Stripe takes 0.8% (at most $5), Artist Sphere keeps its cut", () => {
  assert.deepStrictEqual(bankQuote(20000), { amount: 20000, platform: 580, fee: 746, total: 20746 });
  assert.deepStrictEqual(bankQuote(1000000), { amount: 1000000, platform: 7500, fee: 8000, total: 1008000 });
  // Over $15,000 the cap becomes 0.5%: $250 on $50,000.
  assert.deepStrictEqual(bankQuote(5000000), { amount: 5000000, platform: 25000, fee: 25500, total: 5025500 });
  for (const amount of [100, 999, 5000, 20000, 61000, 62500, 100000, 1500000, 5000000]) {
    const q = bankQuote(amount);
    assert.strictEqual(q.total, q.amount + q.fee);
    assert.ok(q.fee - achFee(q.total) >= q.platform - 1, `amount ${amount}`);
    assert.ok(q.fee - achFee(q.total) <= q.platform + 1, `amount ${amount}: not overcharging`);
    // Much cheaper than a card for the payer.
    assert.ok(q.total <= quote(amount).total, `amount ${amount}`);
  }
  // Even the biggest bank payment covers Stripe's payout fee (0.25% + 25¢) and the $2 monthly fee.
  assert.ok(bankQuote(5000000).platform > 5000000 / 400 + 25 + 200);
});

test("tickets: 5% + 99¢ a ticket for Artist Sphere, on top", () => {
  assert.deepStrictEqual(ticketQuote(2000, 1), { amount: 2000, platform: 199, fee: 296, total: 2296 });
  assert.deepStrictEqual(ticketQuote(4000, 2), { amount: 4000, platform: 398, fee: 561, total: 4561 });
  for (const [subtotal, count] of [[100, 1], [1500, 4], [100000, 10], [5000, 1]]) {
    const q = ticketQuote(subtotal, count);
    assert.strictEqual(q.platform, Math.round(subtotal * 0.05) + 99 * count);
    assert.ok(q.fee - stripeFee(q.total) >= q.platform - 1, `${subtotal}/${count}`);
  }
});

test("the recipient gets the full amount and Artist Sphere keeps its 2.9%", () => {
  for (const amount of [100, 101, 999, 2500, 12345, 30000, 99999, 1000000]) {
    const q = quote(amount);
    assert.strictEqual(q.total, q.amount + q.fee);
    assert.strictEqual(q.platform, Math.min(7500, Math.round(amount * 0.029)), `amount ${amount}`);
    // What Artist Sphere's Stripe account keeps after Stripe's fee: the cut, give or take a cent.
    const kept = q.fee - stripeFee(q.total);
    assert.ok(kept >= q.platform - 1, `amount ${amount}: kept ${kept}`);
    // And not overcharging: one cent less wouldn't have covered it.
    assert.ok(q.total - 1 - stripeFee(q.total - 1) < amount + q.platform + 1, `amount ${amount}`);
  }
});
