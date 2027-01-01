import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

test("Paystack writer source contracts reject legacy and broad writes", async () => {
  const webhook = await readFile("supabase/functions/paystack-webhook/index.ts", "utf8");
  const verify = await readFile("supabase/functions/paystack-verify/index.ts", "utf8");
  const writer = await readFile("supabase/migrations/20270101023500_paystack_verified_receipt_writer.sql", "utf8");
  const read = await readFile("supabase/migrations/20270101023510_verified_paystack_receipt_read.sql", "utf8");

  assert.doesNotMatch(webhook, /x-paystack-signature/);
  assert.doesNotMatch(webhook, /from\("global_revenue_ledger"\)/);
  assert.doesNotMatch(verify, /from\("global_revenue_ledger"\)/);
  assert.match(webhook, /paystack_webhook_signature/);
  assert.match(verify, /server_to_server_success/);
  assert.match(webhook, /velora_record_verified_paystack_receipt/);
  assert.match(verify, /velora_record_verified_paystack_receipt/);
  assert.match(writer, /CREATE ROLE velora_paystack_receipt_writer NOLOGIN/);
  assert.match(writer, /REVOKE INSERT,UPDATE,DELETE ON public\.global_revenue_ledger FROM public,anon,authenticated,service_role/);
  assert.match(writer, /GRANT EXECUTE ON FUNCTION public\.velora_record_verified_paystack_receipt/);
  assert.match(read, /paystack_webhook_signature/);
  assert.match(read, /server_to_server_success/);
});

test("Paystack SQL fixture covers mismatch, direct write, and authenticated denial", async () => {
  const sqlTest = await readFile("supabase/tests/paystack_verified_receipt_writer_test.sql", "utf8");
  assert.match(sqlTest, /mismatched reference or forged evidence was accepted/);
  assert.match(sqlTest, /direct shared-role ledger insert was allowed/);
  assert.match(sqlTest, /authenticated role invoked the Paystack writer/);
  assert.match(sqlTest, /duplicate Paystack receipt was not idempotent/);
  assert.match(sqlTest, /ambiguous owner organization was accepted/);
});


test("Paystack webhook persists the validated signing timestamp and never invents paid time", async () => {
  const webhook = await readFile("supabase/functions/paystack-webhook/index.ts", "utf8");
  const verify = await readFile("supabase/functions/paystack-verify/index.ts", "utf8");
  assert.match(webhook, /const timestampPart = signature\.split\(","\)/);
  assert.match(webhook, /signatureTimestamp = timestampPart \? new Date\(Number\(timestampPart\.slice\(2\)\) \* 1000\)\.toISOString\(\) : null/);
  assert.match(webhook, /!signatureTimestamp/);
  assert.doesNotMatch(webhook, /tx\.paid_at \|\| new Date\(\)\.toISOString\(\)/);
  assert.doesNotMatch(verify, /tx\.paid_at \|\| new Date\(\)\.toISOString\(\)/);
  assert.match(webhook, /Number\.isSafeInteger\(Number\(tx\?\.amount\)\)/);
  assert.match(verify, /Number\.isSafeInteger\(Number\(tx\?\.amount\)\)/);
});

test("Paystack receipt writer fails closed for ambiguous owner organizations and conflicting replays", async () => {
  const writer = await readFile("supabase/migrations/20270101023500_paystack_verified_receipt_writer.sql", "utf8");
  assert.match(writer, /SELECT count\(\*\), \(array_agg\(o\.id ORDER BY o\.id\)\)\[1\]/);
  assert.match(writer, /v_org_count <> 1/);
  assert.match(writer, /v_order\.paid_at <> p_paid_at/);
  assert.match(writer, /global_revenue_ledger\.amount=excluded\.amount/);
  assert.match(writer, /global_revenue_ledger\.currency_code=excluded\.currency_code/);
  assert.match(writer, /global_revenue_ledger\.evidence_notes::jsonb->>'transaction_id'/);
});


test("owner-operated store reconciliation uses the same live-transaction receipt writer", async () => {
  const adminOps = await readFile("supabase/functions/store-admin-ops/index.ts", "utf8");
  assert.match(adminOps, /tx\.domain!==["']live["']/);
  assert.match(adminOps, /velora_record_verified_paystack_receipt/);
  assert.match(adminOps, /p_verification:["']server_to_server_success["']/);
  assert.match(adminOps, /p_transaction_id:transactionId/);
  assert.doesNotMatch(adminOps, /tx\.paid_at\s*\|\|\s*new Date\(\)/);
});

test("Paystack PG17 fixture seeds the seller identity and exact provider paid_at", async () => {
  const sqlTest = await readFile("supabase/tests/paystack_verified_receipt_writer_test.sql", "utf8");
  assert.match(sqlTest, /insert into public\.organizations\(id,owner_id,name\)/);
  assert.doesNotMatch(sqlTest, /insert into public\.organizations\(id,owner_id\)\s+values\([^;]*'VELORA INTELLIGENCE'/);
  assert.doesNotMatch(sqlTest, /900001,25000,'NGN',now\(\)/);
});

test("Paystack writer rejects a null verification mode", async () => {
  const writer = await readFile("supabase/migrations/20270101023500_paystack_verified_receipt_writer.sql", "utf8");
  const sqlTest = await readFile("supabase/tests/paystack_verified_receipt_writer_test.sql", "utf8");
  assert.match(writer, /p_verification is null\s+OR p_verification not in/);
  assert.match(sqlTest, /null Paystack verification mode was accepted/);
});
