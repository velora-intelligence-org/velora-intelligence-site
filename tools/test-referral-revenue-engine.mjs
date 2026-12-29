import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync("supabase/functions/velora-referral-revenue-engine/index.ts", "utf8");
const migration = readFileSync("supabase/migrations/20261229210000_manual_revenue_owner_rpc.sql", "utf8");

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

test("manual revenue writes use a narrow owner-authenticated database RPC, not shared service_role", () => {
  assert.match(source, /userClient\\.rpc\\("velora_record_manual_revenue"/);
  assert.doesNotMatch(source, /admin\\.from\\("global_revenue_ledger"\\)\\.insert/);
  assert.match(migration, /SECURITY DEFINER/);
  assert.match(migration, /v_actor := auth\\.uid\\(\\)/);
  assert.match(migration, /o\\.owner_id=v_actor/);
  assert.match(migration, /p_entry_type NOT IN \\('expected_commission','commission_agreement','invoice'\\)/);
  assert.match(migration, /payment_reference,evidence_url,evidence_notes,notes,verified_at,verified_by,store_order_id/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\\.velora_record_manual_revenue/);
  assert.match(migration, /FROM PUBLIC,anon,service_role/);
  assert.match(migration, /TO authenticated/);
});

test("manual revenue commission and date fields are validated before RPC", () => {
  assert.match(source, /commissionRate < 0 \\|\\| commissionRate > 100/);
  assert.match(source, /const validDate =/);
  assert.match(source, /YYYY-MM-DD/);
});
