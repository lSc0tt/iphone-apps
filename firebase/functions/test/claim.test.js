const test = require("node:test");
const assert = require("node:assert");
const { newCode, hashCode, normalizeCode } = require("../claim");

test("claim codes are 10 unambiguous characters in two groups", () => {
  for (let i = 0; i < 200; i++) {
    const c = newCode();
    assert.match(c, /^[A-HJ-NP-Z2-9]{5}-[A-HJ-NP-Z2-9]{5}$/);
  }
});

test("codes match however they're typed", () => {
  assert.equal(normalizeCode(" abcde-fgh23 "), "ABCDEFGH23");
  assert.equal(hashCode("abcde fgh23"), hashCode("ABCDE-FGH23"));
  assert.notEqual(hashCode("ABCDE-FGH23"), hashCode("ABCDE-FGH24"));
});
