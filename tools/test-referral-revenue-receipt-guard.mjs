import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const source = readFileSync(new URL("../supabase/functions/velora-referral-revenue-engine/index.ts", import.meta.url), "utf8");
const config = readFileSync(new URL("../supabase/config.toml", import.meta.url), "utf8");

assert.ok(source.includes("auth.getUser(token)"));
assert.ok(source.includes("actor.id !== OWNER_ID"));
assert.ok(source.includes('const ORIGIN = "https://velora-intelligence-site.vercel.app"'));
assert.ok(source.includes('req.headers.get("origin") !== ORIGIN'));
assert.ok(!source.includes("odorhenry002.github.io"));
assert.ok(config.includes("[functions.velora-referral-revenue-engine]") && config.includes("verify_jwt = false"));

const receiptGuard = source.indexOf('if (type === "receipt")');
const ledgerInsert = source.indexOf('admin.from("global_revenue_ledger").insert');
assert.ok(receiptGuard >= 0 && receiptGuard < ledgerInsert, "receipt rejection must occur before ledger insertion");
assert.ok(source.includes("Receipt creation is disabled until an independent Paystack verification record is available"));
assert.ok(source.includes("counted_as_collected: false"));
assert.ok(source.includes('const allowedTypes = ["expected_commission", "commission_agreement", "invoice"]'));
assert.ok(!source.includes('const status = type === "receipt" ? "verified"'));
assert.ok(!source.includes("isReceipt"));
console.log("Referral revenue receipt fail-closed contracts passed.");
