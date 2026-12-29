import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const source = readFileSync(new URL("../supabase/functions/velora-referral-revenue-engine/index.ts", import.meta.url), "utf8");
const config = readFileSync(new URL("../supabase/config.toml", import.meta.url), "utf8");

assert.match(source, /auth\\.getUser\\(token\\)/);
assert.match(source, /actor\\.id !== OWNER_ID/);
assert.match(source, /ALLOWED_ORIGINS = new Set/);
assert.match(source, /https:\\/\\/velora-intelligence-site\\.vercel\\.app/);
assert.match(source, /ALLOWED_ORIGINS\\.has\\(origin\\)/);
assert.match(source, /Access-Control-Allow-Origin/);
assert.match(source, /Origin not allowed/);
assert.doesNotMatch(source, /const ORIGIN =/);
assert.match(config, /\\[functions\\.velora-referral-revenue-engine\\]\\s*verify_jwt = false/);

const receiptGuard = source.indexOf('if (type === "receipt")');
const ledgerInsert = source.indexOf('admin.from("global_revenue_ledger").insert');
assert.ok(receiptGuard >= 0 && receiptGuard < ledgerInsert, "receipt rejection must occur before ledger insertion");
assert.match(source, /Receipt creation is disabled until an independent Paystack verification record is available/);
assert.match(source, /counted_as_collected: false/);
assert.match(source, /const allowedTypes = \\["expected_commission", "commission_agreement", "invoice"\\]/);
assert.doesNotMatch(source, /const status = .*"verified"/);
assert.doesNotMatch(source, /verified_at: isReceipt|verified_by: isReceipt|payment_reference: isReceipt|isReceipt/);
assert.match(source, /counted_as_collected: false/);
console.log("Referral revenue receipt fail-closed contracts passed.");
