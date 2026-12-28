import { isTrustedPaystackReceipt, manualReceiptStatus } from "./velora-revenue-evidence.ts";

Deno.test("manual receipt evidence can never self-verify collected revenue", () => {
  if (manualReceiptStatus() !== "reported") {
    throw new Error("Owner-entered receipt evidence must remain reported pending independent verification");
  }
});

Deno.test("only a linked Paystack server-verified receipt qualifies as trusted", () => {
  const trusted = {
    entry_type: "receipt",
    status: "verified",
    store_order_id: "c7f3f73c-48e9-4f4f-8c55-89b4f7b6a1a1",
    verified_by: null,
    evidence_notes: '{"provider":"Paystack","verification":"server_to_server_success"}',
  };
  if (!isTrustedPaystackReceipt(trusted)) throw new Error("Expected the Paystack order receipt to qualify");

  const manual = { ...trusted, store_order_id: null, verified_by: "owner-user-id", evidence_notes: "bank screenshot and reference" };
  if (isTrustedPaystackReceipt(manual)) throw new Error("Manual receipt evidence must not qualify");

  const unlinked = { ...trusted, store_order_id: null };
  if (isTrustedPaystackReceipt(unlinked)) throw new Error("Receipt without a linked order must not qualify");

  const missingMarker = { ...trusted, evidence_notes: "Paystack success claimed by owner" };
  if (isTrustedPaystackReceipt(missingMarker)) throw new Error("A free-text claim must not qualify");

  const wrongType = { ...trusted, entry_type: "invoice" };
  if (isTrustedPaystackReceipt(wrongType)) throw new Error("An invoice must not qualify as collected revenue");
});
