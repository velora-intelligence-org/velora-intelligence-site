import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const page = readFileSync("submission-operations.html", "utf8");

test("dashboard distinguishes source verification from a fresh verified-open status", () => {
  assert.match(page, /Source-verified opportunities/);
  assert.match(page, /Verified open \(checked within 24 hours\)/);
  assert.match(page, /current_status_verification','verified_open'/);
  assert.match(page, /current_status_checked_at',sinceIso/);
  assert.match(page, /current_status_checked_at',nowIso/);
  assert.match(page, /source_verified',true/);
});

test("submission reference evidence is not presented as a verified provider receipt", () => {
  assert.match(page, /Submitted with reference\/evidence \(not receipt-verified\)/);
  assert.match(page, /not, by itself, a provider-verified receipt/);
  assert.doesNotMatch(page, /Evidence-confirmed submissions/);
});

test("verified store-order receipt count requires a verified ledger receipt and order binding", () => {
  assert.match(page, /from\('global_revenue_ledger'\)/);
  assert.match(page, /eq\('entry_type','receipt'\)/);
  assert.match(page, /eq\('status','verified'\)/);
  assert.match(page, /not\('verified_at','is',null\)/);
  assert.match(page, /not\('store_order_id','is',null\)/);
});

test("contract payment evidence is counted separately without summing mixed currencies", () => {
  assert.match(page, /from\('commercial_contracts'\)/);
  assert.match(page, /not\('payment_evidence_url','is',null\)/);
  assert.match(page, /not\('received_at','is',null\)/);
  assert.match(page, /Contract payment evidence records/);
  assert.doesNotMatch(page, /revenue:m\.reconciled_revenue/);
  assert.match(page, /No amounts are summed across currencies/);
});
