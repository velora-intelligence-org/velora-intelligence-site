import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../supabase/functions/velora-referral-revenue-engine/index.ts", import.meta.url), "utf8");
const config = readFileSync(new URL("../supabase/config.toml", import.meta.url), "utf8");

assert.ok(source.includes("auth.getUser(token)"), "endpoint must validate the bearer token with Supabase Auth");
assert.ok(source.includes("actor.id !== OWNER_ID"), "endpoint must enforce the configured owner");
assert.ok(source.includes("const ALLOWED_ORIGINS = new Set("), "endpoint must use an explicit origin allowlist");
assert.ok(source.includes("https://velora-intelligence-site.vercel.app"), "canonical Vercel origin must be allowed");
assert.ok(source.includes("ALLOWED_ORIGINS.has(origin)"), "origin checks must use exact allowlist membership");
assert.ok(source.includes("Access-Control-Allow-Origin"), "allowed origins must receive CORS response headers");
assert.ok(source.includes("Origin not allowed"), "untrusted origins must be rejected");
assert.ok(!source.includes("const ORIGIN ="), "legacy single-origin configuration must be removed");
assert.ok(config.includes("[functions.velora-referral-revenue-engine]"), "function config section must exist");
assert.match(config, /^verify_jwt = false$/m, "function handler retains its documented JWT validation mode");

const receiptGuard = source.indexOf('if (type === "receipt")');
const ledgerInsert = source.indexOf('admin.from("global_revenue_ledger").insert');
assert.ok(receiptGuard >= 0 && receiptGuard < ledgerInsert, "receipt rejection must occur before ledger insertion");
assert.ok(source.includes("Receipt creation is disabled until an independent Paystack verification record is available"));
assert.ok(source.includes("counted_as_collected: false"));
assert.ok(source.includes('const allowedTypes = ["expected_commission", "commission_agreement", "invoice"]'));
assert.ok(!source.includes('const status = isReceipt'), "manual receipts must not be assigned a status");
assert.ok(!source.includes("verified_at: isReceipt") && !source.includes("verified_by: isReceipt"));

const dashboardStart = source.indexOf('if (action === "dashboard")');
const dashboardEnd = source.indexOf('if (action === "create_prospect")', dashboardStart);
assert.ok(dashboardStart >= 0 && dashboardEnd > dashboardStart, "dashboard handler must remain present");
const dashboard = source.slice(dashboardStart, dashboardEnd);
assert.ok(!dashboard.includes('from("global_revenue_ledger")'), "dashboard must not query untrusted receipt rows");
assert.ok(dashboard.includes("verified_receipts: 0"), "dashboard must report zero trusted receipts");
assert.ok(dashboard.includes("verified_receipts: []"), "dashboard must withhold receipt rows");
assert.ok(dashboard.includes("withheld_pending_trusted_verifier"), "dashboard must disclose withheld verification");

console.log("Referral revenue receipt fail-closed contracts passed.");
