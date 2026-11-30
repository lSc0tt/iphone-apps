// `npm test` from firebase/functions. The same cases as PaymentsTests.swift, so the server's fee
// math can't drift from what the app shows.
const test = require("node:test");
const assert = require("node:assert");
const { quote } = require("../payments");

const stripeFee = (total) => Math.round(total * 0.029) + 30;

test("matches the app", () => {
  assert.deepStrictEqual(quote(30000), { amount: 30000, fee: 927, total: 30927 });
  assert.deepStrictEqual(quote(100), { amount: 100, fee: 34, total: 134 });
});

test("the recipient gets the full amount", () => {
  for (const amount of [100, 101, 999, 2500, 12345, 30000, 99999, 1000000]) {
    const q = quote(amount);
    assert.strictEqual(q.total, q.amount + q.fee);
    assert.ok(q.total - stripeFee(q.total) >= amount - 1, `amount ${amount}`);
    assert.ok(q.total - 1 - stripeFee(q.total - 1) < amount + 1, `amount ${amount}`);
  }
});
