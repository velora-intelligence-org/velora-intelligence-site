import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync("supabase/functions/velora-referral-revenue-engine/index.ts", "utf8");

test("revenue engine cannot create collected receipts", () => {
  assert.match(source, /const allowedTypes = \["expected_commission", "commission_agreement", "invoice"\]/);
  assert.doesNotMatch(source, /"expected_commission", "commission_agreement", "invoice", "receipt"/);
  assert.match(source, /payment_reference: null, evidence_url: null/);
  assert.match(source, /verified_at: null, verified_by: null/);
  assert.match(source, /counted_as_collected: false/);
  assert.doesNotMatch(source, /const status = .*"verified"/);
});

test("payment references and receipt evidence are rejected on manual revenue entries", () => {
  assert.match(source, /if \(paymentRef \|\| evidenceUrl\) return reply\(409/);
  assert.match(source, /Payment references and receipt evidence can only be recorded by the verified payment reconciliation flow/);
});

test("revenue engine accepts only the canonical production origin", () => {
  assert.match(source, /const ORIGIN = "https:\/\/velora-intelligence-site\.vercel\.app"/);
  assert.match(source, /if \(origin !== ORIGIN\)/);
  assert.doesNotMatch(source, /Access-Control-Allow-Origin": "\*"/);
});

test("revenue dashboard distinguishes verified receipts from other ledger events", () => {
  assert.match(source, /\.eq\("entry_type", "receipt"\)\.eq\("status", "verified"\)/);
});
