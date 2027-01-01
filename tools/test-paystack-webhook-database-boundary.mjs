import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const migration = await readFile(
  new URL("../supabase/migrations/20270101030000_paystack_database_verified_webhook.sql", import.meta.url),
  "utf8",
);
const sqlTest = await readFile(
  new URL("../supabase/tests/paystack_webhook_trust_boundary_test.sql", import.meta.url),
  "utf8",
);
const handler = await readFile(
  new URL("../supabase/functions/paystack-webhook/index.ts", import.meta.url),
  "utf8",
);
const apiVerify = await readFile(
  new URL("../supabase/functions/paystack-verify/index.ts", import.meta.url),
  "utf8",
);
const adminOps = await readFile(
  new URL("../supabase/functions/store-admin-ops/index.ts", import.meta.url),
  "utf8",
);
const settingsPage = await readFile(
  new URL("../paystack-webhook-settings.html", import.meta.url),
  "utf8",
);
const revenuePage = await readFile(
  new URL("../global-revenue-intelligence-commission-reconciliation-engine.html", import.meta.url),
  "utf8",
);
const digitalDelivery = await readFile(
  new URL("../supabase/functions/store-digital-delivery/index.ts", import.meta.url),
  "utf8",
);

test("Paystack verifier isolates Vault access from shared service_role", () => {
  assert.match(migration, /CREATE ROLE velora_paystack_verifier NOLOGIN/);
  assert.match(migration, /ALTER ROLE velora_paystack_verifier NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOLOGIN NOINHERIT BYPASSRLS/);
  assert.match(migration, /REVOKE velora_paystack_verifier FROM service_role, authenticated, anon/);
  assert.match(migration, /REVOKE ALL ON SCHEMA vault FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(migration, /REVOKE ALL ON vault\.decrypted_secrets FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(migration, /REVOKE ALL ON ALL FUNCTIONS IN SCHEMA vault FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(migration, /ALTER VIEW private\.velora_paystack_live_webhook_secrets OWNER TO supabase_admin/);
  assert.match(migration, /GRANT SELECT ON private\.velora_paystack_live_webhook_secrets TO velora_paystack_verifier/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION vault\._crypto_aead_det_decrypt\(bytea,bytea,bigint,bytea,bytea\) TO velora_paystack_verifier/);
  assert.match(sqlTest, /SET ROLE service_role;[\s\S]*?SET ROLE velora_paystack_verifier/);
  assert.match(sqlTest, /service_role unexpectedly assumed the Paystack verifier identity/);
  assert.doesNotMatch(migration, /GRANT\s+.*vault\.decrypted_secrets\s+TO\s+service_role/i);
});

test("only explicitly registered live Paystack signing secrets are visible to verifier", () => {
  assert.match(migration, /VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET/);
  assert.match(migration, /left\(d\.decrypted_secret,6\)='whsec_'/);
  assert.match(migration, /Only the workspace owner can register the Paystack webhook signing secret/);
  assert.match(migration, /Only the workspace owner can retire a Paystack webhook signing secret/);
  assert.match(migration, /pg_advisory_xact_lock\(hashtextextended\(p_secret_name,0\)\)/);
});

test("modern Paystack-Signature is the only accepted isolated HMAC format", () => {
  assert.match(migration, /convert_to\(v_timestamp_text\|\|'.','UTF8'\)\|\|v_raw_body/);
  assert.match(migration, /signature_timestamp_out_of_window/);
  assert.match(migration, /\[0-9\]\{10\}/);
  assert.match(migration, /private\.constant_time_bytea_equal/);
  assert.match(migration, /v_key_id ~ '\^whk_/);
  assert.match(migration, /provider_key_id text NOT NULL UNIQUE/);
  assert.match(migration, /v_key_ids\[v_sig_index\]<>v_secret\.provider_key_id/);
  assert.match(sqlTest, /whk_test_next/);
  assert.match(sqlTest, /rotation_second_signature_accepted/);
  assert.match(sqlTest, /regexp_replace\(:'modern_signature','v1=whk_test:\[0-9a-f\]\{128\}'/);
  assert.match(sqlTest, /stale_timestamp_status/);
  assert.match(sqlTest, /test_mode_processed/);
  assert.match(migration, /legacy_state_guard/);
  assert.match(migration, /v_sig_hex ~\* '\^\[0-9a-f\]\{128\}\$'/);
});

test("only verified database authority can mark orders paid or verify provider receipts", () => {
  assert.match(migration, /CREATE TRIGGER guard_store_order_paid_transition/);
  assert.match(migration, /Only the trusted Paystack verifier can mark a store order paid/);
  assert.match(migration, /Store order payment identity is immutable outside the trusted Paystack verifier/);
  assert.ok(migration.includes("IF current_user<>'velora_paystack_verifier'") &&
    migration.includes("NEW.amount_kobo IS DISTINCT FROM OLD.amount_kobo"),
    "payment identity guard must apply to every order status");
  assert.ok(!migration.includes("IF OLD.status='paid' AND current_user<>'velora_paystack_verifier'"),
    "payment identity must not be protected only after the paid transition");
  assert.match(sqlTest, /pending order payment identity unexpectedly mutable/);

  assert.match(migration, /CREATE TRIGGER guard_global_revenue_verification/);
  assert.match(migration, /CREATE TRIGGER guard_verified_revenue_delete/);
  assert.match(migration, /BEFORE DELETE ON public\.global_revenue_ledger/);
  assert.match(migration, /Verified revenue entries are immutable/);
  assert.match(migration, /Receipt verification must be performed by the trusted Paystack webhook verifier/);
  assert.match(migration, /REVOKE INSERT,UPDATE,DELETE ON public\.global_revenue_ledger FROM service_role/);
  assert.match(migration, /REVOKE DELETE,TRUNCATE,TRIGGER ON public\.store_orders FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(migration, /REVOKE TRUNCATE,TRIGGER ON public\.global_revenue_ledger FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(migration, /REVOKE INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER ON public\.store_order_fulfilments FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(migration, /REVOKE ALL ON FUNCTION private\.velora_process_paystack_webhook_core\(text,text\) FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(migration, /ALTER FUNCTION private\.velora_process_paystack_webhook_core\(text,text\) OWNER TO velora_paystack_verifier/);
  assert.doesNotMatch(migration, /p_legacy_signature|sk_live_/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION auth\.role\(\) TO velora_paystack_verifier/);
  assert.match(migration, /GRANT UPDATE\(status,paid_at,updated_at\) ON public\.store_orders TO velora_paystack_verifier/);
  assert.match(migration, /CREATE ROLE velora_fulfilment_admin_executor NOLOGIN/);
  assert.match(migration, /OWNER TO velora_fulfilment_admin_executor/);
  assert.doesNotMatch(migration, /GRANT UPDATE\(updated_at\) ON public\.store_orders TO velora_fulfilment_admin_executor/);
  assert.match(migration, /velora_update_store_order_fulfilment/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.velora_update_store_order_fulfilment[\s\S]*TO authenticated/);
});

test("signed events are bound to a real pending or failed order and idempotent transaction", () => {
  assert.match(migration, /payload_sha256 text NOT NULL UNIQUE/);
  assert.match(migration, /transaction_id text UNIQUE/);
  assert.match(migration, /WHERE o\.id=v_order_id AND o\.paystack_reference=v_reference/);
  assert.match(migration, /v_order\.amount_kobo IS DISTINCT FROM v_amount_minor/);
  assert.match(migration, /v_order\.currency_code IS DISTINCT FROM v_currency/);
  assert.match(migration, /v_order\.product_slug IS DISTINCT FROM v_product_slug/);
  assert.match(migration, /v_order\.status NOT IN \('pending','failed'\)/);
  assert.match(migration, /WHERE id=v_order\.id AND status IN \('pending','failed'\)/);
  assert.match(migration, /legacy_state_guard/);
  assert.match(migration, /coalesce\(v_data->>'domain',''\)<>'live'/);
  assert.match(migration, /provider_paid_at_missing/);
  assert.match(migration, /provider_paid_at_invalid/);
  assert.match(migration, /provider_paid_at_out_of_range/);
  assert.ok(migration.includes("v_transaction_id::numeric<=0"));
  assert.ok(migration.includes("T[0-9]{2}:[0-9]{2}:[0-9]{2}"));
  assert.match(sqlTest, /missing_paid_at_reason/);
  assert.match(sqlTest, /invalid_paid_at_reason/);
  assert.match(sqlTest, /usd_processed/);
  assert.match(sqlTest, /currency_code='USD'/);
  assert.doesNotMatch(migration, /coalesce\(nullif\(v_data->>'paid_at',''\)::timestamptz,now\(\)/);
  assert.ok(migration.includes("coalesce(v_data->>'currency','') !~ '^[A-Z]{3}$'"));
  assert.match(migration, /ON CONFLICT \(organization_id,store_order_id\) DO NOTHING/);
});

test("owner settings page registers and retires Vault secrets without browser persistence", () => {
  assert.match(settingsPage, /supabase\.rpc\('velora_register_paystack_webhook_secret'/);
  assert.match(settingsPage, /supabase\.rpc\('velora_retire_paystack_webhook_secret'/);
  assert.match(settingsPage, /whsec_/);
  assert.match(settingsPage, /providerKeyId/);
  assert.match(settingsPage, /p_provider_key_id:providerKeyId/);
  assert.match(settingsPage, /document\.getElementById\('secret'\)\.value=''/);
  assert.doesNotMatch(settingsPage, /localStorage|sessionStorage|console\.log/);
  assert.match(revenuePage, /paystack-webhook-settings\.html/);
  assert.match(revenuePage, /Receipt settlement can only be verified by the trusted Paystack webhook verifier/);
  assert.match(revenuePage, /Receipt settlement cannot be verified by a workspace user/);
  assert.match(revenuePage, /Awaiting provider-confirmed settlement/);
});

test("other Paystack API verification paths cannot bypass signed webhook reconciliation", () => {
  assert.match(apiVerify, /pending_signed_webhook/);
  assert.match(apiVerify, /https:\/\/velora-intelligence-site\.vercel\.app/);
  assert.match(apiVerify, /allowedOrigins = new Set/);
  assert.doesNotMatch(apiVerify, /Access-Control-Allow-Origin.*\*/);
  assert.match(apiVerify, /provider_verified: true/);
  assert.match(digitalDelivery, /database-verified signed Paystack receipt/);
  assert.doesNotMatch(apiVerify, /\.from\("store_orders"\)\s*\.update\(\{[\s\S]{0,100}status:\s*"paid"/);
  assert.doesNotMatch(apiVerify, /\.from\("global_revenue_ledger"\)/);
  assert.doesNotMatch(apiVerify, /\.from\("store_order_fulfilments"\)/);
  assert.match(adminOps, /awaiting_signed_webhook/);
  assert.match(adminOps, /https:\/\/velora-intelligence-site\.vercel\.app/);
  assert.doesNotMatch(adminOps, /odorhenry002\.github\.io/);
  assert.match(adminOps, /tx\.domain!==\"live\"/);
  assert.match(adminOps, /Number\.isSafeInteger\(Number\(tx\.amount\)\)/);
  assert.doesNotMatch(adminOps, /\.from\("store_orders"\)\.update\(\{\s*status:\s*"paid"/);
});

test("workspace owner fulfilment updates use a dedicated isolated RPC", () => {
  assert.ok(adminOps.includes('userClient.rpc("velora_update_store_order_fulfilment"'));
  assert.ok(!adminOps.includes('.from("store_order_fulfilments")\n      .upsert'));
  assert.ok(sqlTest.includes("owner_fulfilment_status"));
  assert.ok(sqlTest.includes("non_owner_fulfilment"));
  assert.ok(sqlTest.includes("has_table_privilege('service_role','public.store_order_fulfilments','UPDATE')"));
});

test("Edge webhook forwards untouched raw bytes and modern signature only", () => {
  assert.match(handler, /new Uint8Array\(await req\.arrayBuffer\(\)\)/);
  assert.match(handler, /paystack-signature/);
  assert.doesNotMatch(handler, /req\.headers\.get\("x-paystack-signature"\)/);
  assert.doesNotMatch(handler, /p_legacy_signature/);
  assert.match(handler, /bytesToBase64\(rawBytes\)/);
  assert.match(handler, /admin\.rpc\("velora_process_paystack_webhook"/);
  assert.doesNotMatch(handler, /PAYSTACK_SECRET_KEY/);
  assert.doesNotMatch(handler, /api\.paystack\.co\/transaction\/verify/);
  assert.doesNotMatch(handler, /\.from\("store_orders"\)/);
  assert.doesNotMatch(handler, /\.from\("global_revenue_ledger"\)/);
});
/);
  assert.match(migration, /ON CONFLICT \(organization_id,store_order_id\) DO NOTHING/);
});

test("owner settings page registers and retires Vault secrets without browser persistence", () => {
  assert.match(settingsPage, /supabase\.rpc\('velora_register_paystack_webhook_secret'/);
  assert.match(settingsPage, /supabase\.rpc\('velora_retire_paystack_webhook_secret'/);
  assert.match(settingsPage, /whsec_/);
  assert.match(settingsPage, /providerKeyId/);
  assert.match(settingsPage, /p_provider_key_id:providerKeyId/);
  assert.match(settingsPage, /document\.getElementById\('secret'\)\.value=''/);
  assert.doesNotMatch(settingsPage, /localStorage|sessionStorage|console\.log/);
  assert.match(revenuePage, /paystack-webhook-settings\.html/);
  assert.match(revenuePage, /Receipt settlement can only be verified by the trusted Paystack server-to-server verifier/);
  assert.match(revenuePage, /Receipt settlement cannot be verified by a workspace user/);
  assert.match(revenuePage, /Awaiting provider-confirmed settlement/);
});

test("other Paystack API verification paths cannot bypass signed webhook reconciliation", () => {
  assert.match(apiVerify, /awaiting_signed_webhook/);
  assert.match(apiVerify, /const allowedOrigins = new Set\(\[\s*"https:\/\/velora-intelligence-site\.vercel\.app",\s*\]\)/);
  assert.doesNotMatch(apiVerify, /odorhenry002\.github\.io|velora-intelligence-site\.netlify\.app/);
  assert.match(apiVerify, /provider_verified: true/);
  assert.match(digitalDelivery, /database-verified signed Paystack receipt/);
  assert.doesNotMatch(apiVerify, /\.from\("store_orders"\)\s*\.update\(\{[\s\S]{0,100}status:\s*"paid"/);
  assert.doesNotMatch(apiVerify, /\.from\("global_revenue_ledger"\)/);
  assert.doesNotMatch(apiVerify, /\.from\("store_order_fulfilments"\)/);
  assert.match(adminOps, /awaiting_signed_webhook/);
  assert.match(adminOps, /https:\/\/velora-intelligence-site\.vercel\.app/);
  assert.doesNotMatch(adminOps, /odorhenry002\.github\.io/);
  assert.match(adminOps, /tx\.domain!==\"live\"/);
  assert.match(adminOps, /Number\.isSafeInteger\(Number\(tx\.amount\)\)/);
  assert.doesNotMatch(adminOps, /\.from\("store_orders"\)\.update\(\{\s*status:\s*"paid"/);
});

test("workspace owner fulfilment updates use a dedicated isolated RPC", () => {
  assert.ok(adminOps.includes('userClient.rpc("velora_update_store_order_fulfilment"'));
  assert.ok(!adminOps.includes('.from("store_order_fulfilments")\n      .upsert'));
  assert.ok(sqlTest.includes("owner_fulfilment_status"));
  assert.ok(sqlTest.includes("non_owner_fulfilment"));
  assert.ok(sqlTest.includes("has_table_privilege('service_role','public.store_order_fulfilments','UPDATE')"));
});

test("Edge webhook forwards untouched raw bytes and modern signature only", () => {
  assert.match(handler, /new Uint8Array\(await req\.arrayBuffer\(\)\)/);
  assert.match(handler, /paystack-signature/);
  assert.doesNotMatch(handler, /req\.headers\.get\("x-paystack-signature"\)/);
  assert.doesNotMatch(handler, /p_legacy_signature/);
  assert.match(handler, /bytesToBase64\(rawBytes\)/);
  assert.match(handler, /admin\.rpc\("velora_process_paystack_webhook"/);
  assert.doesNotMatch(handler, /PAYSTACK_SECRET_KEY/);
  assert.doesNotMatch(handler, /api\.paystack\.co\/transaction\/verify/);
  assert.doesNotMatch(handler, /\.from\("store_orders"\)/);
  assert.doesNotMatch(handler, /\.from\("global_revenue_ledger"\)/);
});
