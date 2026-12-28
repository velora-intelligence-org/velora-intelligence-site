import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const source = readFileSync(new URL("../supabase/functions/store-admin-ops/index.ts", import.meta.url), "utf8");

test("manual Paystack reconciliation rejects non-live domains before any paid-order transition", () => {
  const guard = source.indexOf('if(tx.domain !== "live"');
  const paidTransition = source.indexOf('status:"paid"');
  assert.notEqual(guard, -1, "must explicitly require Paystack live domain");
  assert.notEqual(paidTransition, -1, "must retain the paid-order transition");
  assert.ok(guard < paidTransition, "live-domain and transaction binding checks must precede paid transition");
  assert.match(source, /tx\.status!==\"success\"/);
  assert.match(source, /tx\.reference !== order\.paystack_reference/);
  assert.match(source, /Number\.isSafeInteger\(Number\(tx\.amount\)\)/);
  assert.match(source, /Number\(tx\.amount\) !== Number\(order\.amount_kobo\)/);
  assert.match(source, /tx\.currency !== order\.currency_code/);
  assert.match(source, /No changes were made/);
});

test("reconciliation remains owner-authenticated and cannot accept arbitrary order identifiers", () => {
  assert.match(source, /auth\.getUser\(\)/);
  assert.match(source, /role\",\"owner/);
  assert.match(source, /VELORA INTELLIGENCE/);
  assert.match(source, /Only pending or already-paid orders can be reconciled/);
});
