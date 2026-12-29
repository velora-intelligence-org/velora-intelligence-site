import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const engine = read("supabase/functions/velora-referral-revenue-engine/index.ts");
const page = read("referral-revenue-engine.html");
const ledgerPage = read("global-revenue-intelligence-commission-reconciliation-engine.html");
const webhook = read("supabase/functions/paystack-webhook/index.ts");
const verifier = read("supabase/functions/paystack-verify/index.ts");
const migration = read("supabase/migrations/20261227235900_require_independent_receipt_verification.sql");

test("user-submitted referral payment evidence is never self-verified", () => {
  assert.match(engine, /const status = isReceipt \? "reported"/);
  assert.match(engine, /verified_at: null, verified_by: null/);
  assert.match(engine, /counted_as_collected: false/);
  assert.match(engine, /pending_independent_verification/);
  assert.ok(engine.includes('"https://velora-intelligence-org.github.io"'));
  assert.ok(engine.includes('"https://velora-intelligence-site.vercel.app"'));
  assert.ok(engine.includes("ALLOWED_ORIGINS.has(origin)"));
  assert.ok(!engine.includes('"Access-Control-Allow-Origin": "*"'));
  assert.match(migration, /provider-confirmed settlement is required/);
  assert.ok(migration.includes("new.store_order_id is null"));
  assert.ok(migration.includes("o.user_id = new.created_by"));
  assert.match(migration, /paystack_domain.*live/);
  assert.match(migration, /financial evidence is immutable/);
  assert.ok(migration.includes("new.evidence_url is distinct from old.evidence_url"));
  assert.ok(migration.includes("new.evidence_notes is distinct from old.evidence_notes"));
  assert.ok(migration.includes("new.id is distinct from old.id"));
  assert.match(migration, /cannot be downgraded/);
  assert.doesNotMatch(migration, /Independent receipt review cannot change the reported payment evidence/);
  assert.ok(migration.includes("A verified revenue entry type cannot be changed"));
  assert.ok(migration.includes("A verified revenue entry cannot be downgraded"));
  assert.match(engine, /\.eq\("status", "verified"\)/);
});

test("only server-to-server verified live Paystack orders create verified receipts", () => {
  assert.match(webhook, /tx\?\.domain !== "live"/);
  assert.match(webhook, /tx\?\.status !== "success"/);
  assert.match(webhook, /status: "verified"/);
  assert.match(webhook, /\.update\(receiptPayload\)/);
  assert.match(webhook, /\.eq\("status", "reported"\)/);
  assert.match(webhook, /ignoreDuplicates: true/);
  assert.match(webhook, /const receiptMatches =/);
  assert.match(webhook, /verification: "server_to_server_success"/);
  assert.match(webhook, /amount_minor: tx.amount/);
  assert.match(webhook, /amount_major: majorAmount/);
  assert.match(webhook, /currency: tx.currency/);
  assert.match(verifier, /status: "verified"/);
  assert.match(verifier, /\.update\(receiptPayload\)/);
  assert.match(verifier, /\.eq\("status", "reported"\)/);
  assert.match(verifier, /ignoreDuplicates: true/);
  assert.match(verifier, /const receiptMatches =/);
  assert.match(verifier, /verification: "server_to_server_success"/);
  assert.match(verifier, /amount_minor: tx.amount/);
  assert.match(verifier, /amount_major: majorAmount/);
  assert.match(verifier, /currency: tx.currency/);
});

test("workspace review cannot convert a reported receipt into collected revenue", () => {
  assert.ok(ledgerPage.includes("Only a verified payment provider can confirm settlement"));
  assert.ok(ledgerPage.includes("Awaiting provider-confirmed settlement"));
  assert.ok(ledgerPage.includes("provider-verified receipts"));
  assert.ok(ledgerPage.includes("Provider-verified receipts"));
  assert.ok(!ledgerPage.includes("admin-verified receipts"));
  assert.ok(!ledgerPage.includes("Admin-verified receipts"));
  assert.ok(migration.includes("provider-confirmed settlement is required"));
});


test("revenue dashboards cannot manually verify reported receipts", () => {
  const reconciliation = read("global-revenue-intelligence-commission-reconciliation-engine.html");
  const pipeline = read("commercial-sales-pipeline.html");
  assert.match(reconciliation, /entry\?\.entry_type==='receipt'.*trusted Paystack server-to-server verifier/);
  assert.match(reconciliation, /d\.entry_type===\'receipt\'&&d\.status===\'verified\'.*trusted Paystack server-to-server verifier/);
  assert.match(reconciliation, /\.neq\('entry_type','receipt'\)/);
  assert.doesNotMatch(pipeline, /data-verify-receipt|async function verifyReceipt/);
  assert.match(pipeline, /Awaiting provider-confirmed settlement/);
});

test("referral UI explains that submitted payment evidence is pending verification", () => {
  assert.match(page, /Payment evidence submitted for independent verification/);
  assert.ok(page.includes("User-submitted referral receipts remain reported."));
  assert.ok(page.includes("This workflow currently verifies only matching live Paystack store-order settlements."));
  assert.ok(page.includes("Workspace review alone cannot verify a payment."));
  assert.ok(!page.includes("independent workspace reviewer or provider verification"));
  assert.doesNotMatch(page, /Payment receipt saved with evidence and marked verified/);
});
