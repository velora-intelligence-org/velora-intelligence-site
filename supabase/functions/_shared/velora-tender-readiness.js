const isHttps = (value) => typeof value === "string" && /^https:\/\//i.test(value.trim());

/** Read-only bid gate. Missing evidence is a blocker, never an assumed pass. */
export function assessTenderReadiness(opportunity, options = {}) {
  const now = options.now instanceof Date ? options.now.getTime() : Number(options.now ?? Date.now());
  const maxAgeMs = Number(options.maxAgeMs ?? 7 * 24 * 60 * 60 * 1000);
  const blockers = ["Supplier verification and document-review authority are not backed by database-enforced reviewer evidence."];
  if (opportunity?.source_verified !== true) blockers.push("Official source record is not verified.");
  if (opportunity?.current_status_verification !== "verified_open") blockers.push("Current open status is not verified.");
  const checkedAt = Date.parse(opportunity?.current_status_checked_at ?? "");
  if (!Number.isFinite(checkedAt) || checkedAt > now || now - checkedAt > maxAgeMs) blockers.push("Open-status verification is missing, future-dated, or stale.");
  const deadline = Date.parse(opportunity?.deadline_at ?? "");
  if (!Number.isFinite(deadline)) blockers.push("Closing deadline is missing or invalid.");
  else if (deadline <= now) blockers.push("Closing deadline has passed.");
  if (!isHttps(opportunity?.source_url)) blockers.push("Official source URL is missing or not HTTPS.");
  if (!isHttps(opportunity?.submission_url) || !String(opportunity?.submission_route ?? "").trim()) blockers.push("Official submission route has not been verified.");
  if (!String(opportunity?.buyer_or_counterparty ?? "").trim()) blockers.push("Buyer / contracting authority is not identified.");
  if (!["eligible", "eligible_verified"].includes(String(opportunity?.eligibility_status ?? "").toLowerCase())) blockers.push("Bidder eligibility is not verified.");
  if (opportunity?.supplier_capability_verified !== true) blockers.push("Supplier capability and delivery capacity are not evidenced.");
  if (opportunity?.required_documents_complete !== true) blockers.push("Mandatory supplier documents are not confirmed complete.");
  if (opportunity?.bid_security_confirmed !== true) blockers.push("Bid security / fee requirements have not been checked.");
  return { status: blockers.length ? "blocked_pending_evidence" : "ready_for_human_review", blockers, canSubmit: false };
}
