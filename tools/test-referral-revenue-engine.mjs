import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync("supabase/functions/velora-referral-revenue-engine/index.ts", "utf8");
const migration = readFileSync("supabase/migrations/20261229210000_manual_revenue_owner_rpc.sql", "utf8");
const receiptReadMigration = readFileSync("supabase/migrations/20261229220000_verified_receipt_read_completeness.sql", "utf8");
const sqlTest = readFileSync("supabase/tests/manual_revenue_owner_rpc_test.sql", "utf8");
const page = readFileSync("referral-revenue-engine.html", "utf8");

test("revenue engine cannot create collected receipts", () => {
  assert.match(source, /const allowedTypes = \["expected_commission", "commission_agreement", "invoice"\]/);
  assert.doesNotMatch(source, /"expected_commission", "commission_agreement", "invoice", "receipt"/);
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

test("revenue dashboard reads only verified receipts through the owner-only RPC", () => {
  assert.ok(source.includes('userClient.rpc("velora_list_verified_revenue_receipts", { p_organization_id: organizationId })'));
  assert.ok(!source.includes('admin.from("global_revenue_ledger").select'));
  assert.match(receiptReadMigration, /r\\.entry_type='receipt'\\s+AND r\\.status='verified'/);
  assert.ok(receiptReadMigration.includes("NULLIF(btrim(verified.payment_reference),'') IS NOT NULL"));
  assert.ok(receiptReadMigration.includes("verified.verified_at IS NOT NULL"));
  assert.ok(receiptReadMigration.includes("verified.evidence_url ~* '^https://"));
  assert.ok(receiptReadMigration.includes("lower(btrim(duplicate.payment_reference))=lower(btrim(verified.payment_reference))"));
  assert.ok(sqlTest.includes("pay-duplicate"));
  assert.ok(sqlTest.includes("33333333-3333-4333-8333-333333333333"));
  assert.ok(sqlTest.includes("Missing payment reference"));
  assert.ok(sqlTest.includes("Missing evidence URL"));
  assert.ok(sqlTest.includes("Missing verification time"));
  assert.ok(sqlTest.includes("Malformed evidence URL"));
  assert.ok(sqlTest.includes("Duplicate reference A"));
});

test("manual revenue writes use a narrow owner-authenticated database RPC, not shared service_role", () => {
  assert.ok(source.includes('userClient.rpc("velora_record_manual_revenue"'));
  assert.ok(!source.includes('admin.from("global_revenue_ledger").insert'));
  assert.ok(migration.includes("SECURITY DEFINER"));
  assert.ok(migration.includes("CREATE ROLE velora_manual_revenue_executor NOLOGIN"));
  assert.ok(migration.includes("OWNER TO velora_manual_revenue_executor"));
  assert.ok(migration.includes("REVOKE velora_manual_revenue_executor FROM service_role,authenticated,anon"));
  assert.ok(migration.includes("v_actor uuid := auth.uid()"));
  assert.ok(migration.includes("o.owner_id=v_actor"));
  assert.ok(migration.includes("o.id=p_organization_id"));
  assert.ok(source.includes("const organizationId = clean(body.organization_id, 36)"));
  assert.ok(source.includes(".eq(\"id\", organizationId)"));
  assert.ok(source.includes("org.owner_id !== actor.id"));
  assert.ok(!source.includes("fe577b61-ce5a-4a47-9663-32cf9a19b2d7"));
  assert.ok(migration.includes("organization_id=p_organization_id"));
  assert.ok(!migration.includes("fe577b61-ce5a-4a47-9663-32cf9a19b2d7"));
  assert.ok(migration.includes("p_entry_type NOT IN ('expected_commission','commission_agreement','invoice')"));
  assert.ok(migration.includes("commission_rate,status,event_date,due_date,invoice_reference,notes"));
  assert.ok(!migration.includes("invoice_reference,payment_reference,evidence_url,evidence_notes,notes,verified_at,verified_by,store_order_id"));
  assert.ok(migration.includes("REVOKE ALL ON FUNCTION public.velora_record_manual_revenue"));
  assert.ok(migration.includes("FROM PUBLIC,anon,service_role"));
  assert.ok(migration.includes("TO authenticated"));
  assert.ok(migration.includes("CREATE OR REPLACE FUNCTION public.velora_list_verified_revenue_receipts(p_organization_id uuid)"));
  assert.ok(sqlTest.includes("SET ROLE authenticated"));
  assert.ok(sqlTest.includes("non-owner unexpectedly recorded revenue"));
  assert.ok(sqlTest.includes("manual RPC unexpectedly accepted a receipt"));
  assert.ok(sqlTest.includes("non-owner unexpectedly read verified receipts"));
  assert.ok(sqlTest.includes("PAY-VERIFIED"));
  assert.ok(sqlTest.includes("$cross_workspace_denied$"));
  assert.ok(sqlTest.includes("$workspace_b_owner_allowed$"));
  assert.ok(sqlTest.includes("22222222-2222-4222-8222-222222222222"));
  assert.ok(sqlTest.includes("NOT has_function_privilege('service_role'"));
  assert.ok(sqlTest.includes("velora_manual_revenue_executor"));
  assert.ok(sqlTest.includes("ENABLE ROW LEVEL SECURITY"));
});

test("manual revenue commission and date fields are validated before RPC", () => {
  assert.ok(source.includes("commissionRate < 0 || commissionRate > 100"));
  assert.ok(source.includes("const validDate ="));
  assert.ok(source.includes("YYYY-MM-DD"));
});

test("referral dashboard is workspace-bound and manual UI cannot create receipts", () => {
  assert.match(source, /const organizationId = clean\(body\.organization_id, 36\)/);
  assert.match(source, /\.eq\("id", organizationId\)/);
  assert.match(source, /org\.owner_id !== actor\.id/);
  assert.match(source, /p_organization_id: organizationId/);
  assert.match(page, /organizationId=member\.organization_id/);
  assert.match(page, /organization_id:organizationId/);
  assert.match(page, /\.eq\('organization_id',organizationId\)/);
  assert.doesNotMatch(page, /<option value="receipt">/);
  assert.doesNotMatch(page, /name="payment_reference"/);
  assert.match(page, /independently verified Paystack reconciliation flow/);
});
