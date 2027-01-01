import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

test("Paystack source contracts use the isolated signed-webhook database verifier", async () => {
  const webhook = await readFile("supabase/functions/paystack-webhook/index.ts", "utf8");
  const verify = await readFile("supabase/functions/paystack-verify/index.ts", "utf8");
  const migration = await readFile("supabase/migrations/20270101030000_paystack_database_verified_webhook.sql", "utf8");

  assert.match(webhook, /paystack-signature/);
  assert.doesNotMatch(webhook, /headers\.get\(["']x-paystack-signature["']\)/i);
  assert.doesNotMatch(webhook, /from\("global_revenue_ledger"\)/);
  assert.doesNotMatch(verify, /from\("global_revenue_ledger"\)/);
  assert.match(webhook, /velora_process_paystack_webhook/);
  assert.match(verify, /pending_signed_webhook/);
  assert.match(migration, /CREATE ROLE velora_paystack_verifier NOLOGIN/);
  assert.match(migration, /CREATE TRIGGER guard_store_order_paid_transition/);
  assert.match(migration, /CREATE TRIGGER guard_global_revenue_verification/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.velora_process_paystack_webhook\(text,text\) FROM PUBLIC, anon, authenticated/);
});

test("Paystack SQL fixture covers signed webhook replay and role isolation", async () => {
  const sqlTest = await readFile("supabase/tests/paystack_webhook_trust_boundary_test.sql", "utf8");
  assert.match(sqlTest, /stale_timestamp_status/);
  assert.match(sqlTest, /whk_test_next/);
  assert.match(sqlTest, /rotation_second_signature_accepted/);
  assert.match(sqlTest, /pending order payment identity unexpectedly mutable/);
  assert.match(sqlTest, /SET ROLE service_role;[\s\S]*?SET ROLE velora_paystack_verifier/);
});


test("Paystack webhook preserves signed bytes and never invents paid time", async () => {
  const webhook = await readFile("supabase/functions/paystack-webhook/index.ts", "utf8");
  const verify = await readFile("supabase/functions/paystack-verify/index.ts", "utf8");
  assert.match(webhook, /Preserve the exact bytes Paystack signed/);
  assert.doesNotMatch(webhook, /tx\.paid_at \|\| new Date\(\)\.toISOString\(\)/);
  assert.doesNotMatch(verify, /tx\.paid_at \|\| new Date\(\)\.toISOString\(\)/);
  assert.match(webhook, /rawBytes\.length > 100_000/);
  assert.match(verify, /Number\.isSafeInteger\(Number\(tx\?\.amount\)\)/);
});

test("Paystack database verifier isolates HMAC and replay authority", async () => {
  const migration = await readFile("supabase/migrations/20270101030000_paystack_database_verified_webhook.sql", "utf8");
  assert.match(migration, /CREATE OR REPLACE VIEW private\.velora_paystack_live_webhook_secrets/);
  assert.match(migration, /REVOKE ALL ON vault\.decrypted_secrets FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(migration, /ALTER FUNCTION private\.velora_process_paystack_webhook_core\(text,text\) OWNER TO velora_paystack_verifier/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.velora_process_paystack_webhook\(text,text\) TO service_role/);
});


test("owner-operated store reconciliation requires signed webhook receipt evidence", async () => {
  const adminOps = await readFile("supabase/functions/store-admin-ops/index.ts", "utf8");
  assert.match(adminOps, /tx\.domain!==["']live["']/);
  assert.match(adminOps, /awaiting_signed_webhook/);
  assert.match(adminOps, /Paystack confirms a successful transaction/);
  assert.match(adminOps, /No order or fulfilment records were changed/);
  assert.doesNotMatch(adminOps, /tx\.paid_at\s*\|\|\s*new Date\(\)/);
});

test("Paystack signed-webhook fixture includes live and test mode guards", async () => {
  const sqlTest = await readFile("supabase/tests/paystack_webhook_trust_boundary_test.sql", "utf8");
  assert.match(sqlTest, /test_mode_processed/);
  assert.match(sqlTest, /stale_timestamp_status/);
  assert.match(sqlTest, /rotation_second_signature_accepted/);
  assert.match(sqlTest, /whk_test_next/);
});

test("Paystack webhook only accepted through the database RPC", async () => {
  const webhook = await readFile("supabase/functions/paystack-webhook/index.ts", "utf8");
  assert.match(webhook, /admin\.rpc\("velora_process_paystack_webhook"/);
  assert.doesNotMatch(webhook, /\.from\(["']store_orders["']\)\.update/);
  assert.doesNotMatch(webhook, /\.from\(["']global_revenue_ledger["']\)/);
});
