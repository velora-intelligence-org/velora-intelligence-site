import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const webhook = read("../supabase/functions/paystack-webhook/index.ts");
const verify = read("../supabase/functions/paystack-verify/index.ts");
const admin = read("../supabase/functions/store-admin-ops/index.ts");
const migration = read("../supabase/migrations/20261229133000_paystack_signed_webhook_atomic_receipts.sql") + read("../supabase/migrations/20261229140000_paystack_customer_status_and_legacy_guard.sql");
const webhookMigration = read("../supabase/migrations/20261229133000_paystack_signed_webhook_atomic_receipts.sql");
const settings = read("../paystack-webhook-settings.html");
const revenuePage = read("../global-revenue-intelligence-commission-reconciliation-engine.html");

test("public webhook forwards the exact raw body and timestamped signature to PostgreSQL", () => {
  assert.match(webhook, /req\.arrayBuffer\(\)/);
  assert.match(webhook, /new TextDecoder\("utf-8", \{ fatal: true \}\)/);
  assert.match(webhook, /req\.headers\.get\("paystack-signature"\)/);
  assert.match(webhook, /admin\.rpc\("velora_process_paystack_webhook"/);
  assert.match(webhook, /p_raw_body: rawBody/);
  assert.match(webhook, /p_signature: signature/);
  assert.doesNotMatch(webhook, /PAYSTACK_(?:LIVE_)?WEBHOOK_SECRET|PAYSTACK_SECRET_KEY|x-paystack-signature/);
  assert.doesNotMatch(webhook, /from\(["']store_orders["']\)\.update|from\(["']global_revenue_ledger["']\)/);
  assert.doesNotMatch(webhook, /store_order_fulfilments/);
});

test("browser payment verifier is read-only and waits for the signed webhook", () => {
  assert.match(verify, /rpc\(\s*"velora_get_customer_order_status"/);
  assert.match(verify, /reconciliation_pending/);
  assert.match(verify, /reconciliation_pending/);
  assert.match(verify, /signed webhook/);
  assert.doesNotMatch(verify, /\.update\(|\.insert\(|\.upsert\(|from\(["']store_orders["']\)|from\(["']global_revenue_ledger["']\)/);
});

test("admin API reconciliation admits failed-order recovery but cannot promote paid status without the signed webhook", () => {
  assert.match(admin, /awaiting_signed_webhook/);
  assert.match(admin, /No paid status, revenue receipt or fulfilment record was created/);
  assert.doesNotMatch(admin, /update\(\{\s*status:\s*["']paid["']/);
  assert.match(admin, /tx\.domain!==["']live["']/);
  assert.match(admin, /rpc\("velora_get_store_order_trust_status"/);
  assert.ok(admin.includes('order.status!=="pending" && order.status!=="failed" && order.status!=="paid"'));
});

test("Paystack webhook migration has one transaction and balanced unique SQL function bodies", () => {
  assert.equal((webhookMigration.match(/^\\s*begin\\s*;/gim) || []).length, 1, "migration must open exactly one transaction");
  assert.equal((webhookMigration.match(/^\\s*commit\\s*;/gim) || []).length, 1, "migration must commit exactly once");
  const dollarTags = [...webhookMigration.matchAll(/(\\$[A-Za-z_][A-Za-z0-9_]*\\$|\\$\\$)/g)].map((match) => match[1]);
  const tagCounts = new Map();
  for (const tag of dollarTags) tagCounts.set(tag, (tagCounts.get(tag) || 0) + 1);
  for (const [tag, count] of tagCounts) assert.equal(count % 2, 0, "unbalanced dollar-quoted body: " + tag);
  const functionNames = [...webhookMigration.matchAll(/^\\s*create\\s+(?:or\\s+replace\\s+)?function\\s+([\\w.]+)/gim)].map((match) => match[1].toLowerCase());
  assert.equal(new Set(functionNames).size, functionNames.length, "migration must not define a function more than once");
  assert.equal(functionNames.filter((name) => name === "public.velora_process_paystack_webhook").length, 1);
});
test("database migration owns the provider proof, order transition and immutable receipt boundary", () => {
  assert.match(migration, /extensions\.hmac/);
  assert.match(migration, /private\.velora_verified_paystack_event/);
  assert.match(migration, /v_key_id is distinct from v_secret\.provider_key_id/);
  assert.match(migration, /provider_key_id text not null unique/);
  assert.match(migration, /drop function if exists public\.velora_configure_paystack_webhook_secret\(text,text,boolean\)/);
  assert.match(migration, /guard_store_order_payment_transition/);
  assert.match(migration, /create trigger guard_global_revenue_verification/);
  assert.match(migration, /create trigger guard_verified_revenue_delete/);
  assert.match(migration, /public\.velora_process_paystack_webhook/);
  assert.match(migration, /public\.velora_get_store_order_trust_status/);
  assert.match(migration, /status = 'verified'/);
  assert.match(migration, /verification', 'signed_webhook'/);
  assert.doesNotMatch(migration, /server_to_server_success/);
});

test("workspace UI cannot self-verify a receipt", () => {
  assert.match(revenuePage, /Receipt settlement can only be verified by the trusted Paystack server-to-server verifier/);
  assert.match(revenuePage, /Receipt settlement cannot be verified by a workspace user/);
});

test("owner settings page sends the secret only to the authenticated Vault RPC", () => {
  assert.match(settings, /type="password"/);
  assert.match(settings, /velora_configure_paystack_webhook_secret/);
  assert.match(settings, /velora_deactivate_paystack_webhook_secret/);
  assert.match(settings, /autocomplete="new-password"/);
  assert.match(settings, /document\.getElementById\('secret'\)\.value=''/);
  assert.doesNotMatch(settings, /localStorage|sessionStorage/);
});
