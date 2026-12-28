// This module is deliberately pure: network, registry-scope and persistence gates belong to its caller.
export const GRANTSGOV_STATUSES = Object.freeze(["posted", "forecasted", "closed", "archived"]);

export function normalizeOpportunityId(value) {
  const text = String(value ?? "").trim();
  return /^\d+$/.test(text) ? text.replace(/^0+(?=\d)/, "") : "";
}

export function normalizeOpportunityNumber(value) {
  return String(value ?? "").normalize("NFKC").trim().toUpperCase();
}

export function normalizeOpportunityTitle(value) {
  return String(value ?? "")
    .normalize("NFKC")
    .toLocaleLowerCase("en-US")
    .replace(/[’']/g, "")
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .trim()
    .replace(/\s+/g, " ");
}

function unverified(reason) {
  return { verification: "unverified", isOpen: null, reason };
}

/**
 * Pure, read-only identity/status evaluator. It never mutates source records.
 * The caller must independently enforce source-rights scopes before API calls.
 */
export function evaluateGrantsGovStatus({ stored, detail, searchHits, checkedAt = new Date().toISOString() }) {
  if (!stored || !detail || !Array.isArray(searchHits)) return unverified("malformed_evidence");
  const storedId = normalizeOpportunityId(stored.source_record_id ?? stored.id);
  const storedNumber = normalizeOpportunityNumber(stored.opportunity_number);
  const storedTitle = normalizeOpportunityTitle(stored.title);
  if (!storedId || !storedNumber || !storedTitle) return unverified("stored_identity_incomplete");

  const detailId = normalizeOpportunityId(detail.id);
  const detailNumber = normalizeOpportunityNumber(detail.opportunityNumber);
  const detailTitle = normalizeOpportunityTitle(detail.opportunityTitle);
  if (!detailId || !detailNumber || !detailTitle) return unverified("detail_identity_incomplete");
  if (detailId !== storedId || detailNumber !== storedNumber || detailTitle !== storedTitle) {
    return unverified("detail_identity_mismatch");
  }

  const exactNumberHits = searchHits.filter((hit) =>
    normalizeOpportunityNumber(hit?.number) === storedNumber
  );
  if (exactNumberHits.length !== 1) {
    return unverified(exactNumberHits.length === 0 ? "search_match_missing" : "duplicate_opportunity_number");
  }

  const hit = exactNumberHits[0];
  const hitId = normalizeOpportunityId(hit.id);
  const hitTitle = normalizeOpportunityTitle(hit.title);
  if (!hitId || !hitTitle || hitId !== storedId || hitTitle !== storedTitle) {
    return unverified("search_identity_mismatch");
  }

  const status = String(hit.oppStatus ?? "").trim().toLowerCase();
  if (!GRANTSGOV_STATUSES.includes(status)) return unverified("status_missing_or_unsupported");
  const checked = Date.parse(checkedAt);
  if (!Number.isFinite(checked)) return unverified("invalid_check_time");
  if (!isGrantsGovEvidenceFresh(checkedAt)) return unverified("stale_or_future_check_time");

  if (status === "posted") {
    return { verification: "verified_open", isOpen: true, status, reason: "exact_identity_match", checkedAt: new Date(checked).toISOString() };
  }
  return {
    verification: "verified_not_open",
    isOpen: false,
    status,
    reason: status === "forecasted" ? "forecasted_not_yet_open" : "source_reports_not_open",
    checkedAt: new Date(checked).toISOString()
  };
}

export function isGrantsGovEvidenceFresh(checkedAt, now = Date.now(), maxAgeMs = 24 * 60 * 60 * 1000) {
  const checked = Date.parse(String(checkedAt ?? ""));
  return Number.isFinite(checked) && Number.isFinite(now) && now >= checked && now - checked <= maxAgeMs;
}
