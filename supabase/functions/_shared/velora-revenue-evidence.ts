/** Manual evidence must never be promoted to a trusted receipt. */
export function manualReceiptStatus(): "reported" {
  return "reported";
}

type RevenueReceiptCandidate = {
  entry_type?: unknown;
  status?: unknown;
  store_order_id?: unknown;
  verified_by?: unknown;
  evidence_notes?: unknown;
};

/** Defense-in-depth classifier for rows returned by the dashboard query. */
export function isTrustedPaystackReceipt(value: unknown): boolean {
  if (!value || typeof value !== "object") return false;
  const row = value as RevenueReceiptCandidate;
  return row.entry_type === "receipt" &&
    row.status === "verified" &&
    typeof row.store_order_id === "string" &&
    row.store_order_id.length > 0 &&
    row.verified_by == null &&
    typeof row.evidence_notes === "string" &&
    row.evidence_notes.includes("server_to_server_success");
}
