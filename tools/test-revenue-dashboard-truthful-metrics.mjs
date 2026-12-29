import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");

test("mobile headline does not describe generic verified ledger rows as collected revenue", () => {
  const mobile = read("velora-mobile.html");
  assert.match(mobile, /Ledger entries marked verified \(not confirmed cash\)/);
  assert.doesNotMatch(mobile, /<span>Verified revenue entries<\/span>/);
});

test("operations health withholds cash totals without independently enforced provider authority", () => {
  const health = read("global-operations-health.html");
  assert.match(health, /Collected amount \(withheld\)/);
  assert.match(health, /Provider-verified receipts \(withheld\)/);
  assert.match(health, /independently enforced Paystack verifier authority/);
  assert.match(health, /Withheld pending trusted verifier/);
  assert.doesNotMatch(health, /const money=\{\};let verifiedCount=0/);
  assert.doesNotMatch(health, /Object\.entries\(money\)/);
});

test("invoice and agreement ledger statuses cannot be aggregated as collected cash by this dashboard", () => {
  const health = read("global-operations-health.html");
  assert.match(health, /Collected cash is intentionally withheld/);
  assert.doesNotMatch(health, /\['received','collected','paid'\]/);
});

test("sector revenue dashboard distinguishes user-reported receipts from independently confirmed cash", () => {
  const sector = read("global-sector-revenue-engine.html");
  assert.match(sector, /Cash reported as received \(unverified\)/);
  assert.match(sector, /Received \(reported; unverified\)/);
  assert.match(sector, /A “received” status is a user-reported commercial outcome, not independently confirmed cash/);
});
