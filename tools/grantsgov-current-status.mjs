// Pure, read-only Grants.gov identity and current-status evaluation.
// Network, source-rights and persistence checks must be enforced by the caller.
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

function parseGrantDate(value, endOfDate = false) {
  const text = String(value ?? "").trim();
  if (!text) return null;
  const us = text.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/);
  const iso = text.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (us || iso) {
    const year = Number((us || iso)[3] ?? (us || iso)[1]);
    const month = Number((us || iso)[1] ?? (us || iso)[2]);
    const day = Number((us || iso)[2] ?? (us || iso)[3]);
    // The two input layouts have different capture ordering.
    const y = us ? Number(us[3]) : Number(iso[1]);
    const m = us ? Number(us[1]) : Number(iso[2]);
    const d = us ? Number(us[2]) : Number(iso[3]);
    const date = new Date(Date.UTC(y, m - 1, d, endOfDate ? 23 : 0, endOfDate ? 59 : 0, endOfDate ? 59 : 0, endOfDate ? 999 : 0));
    if (date.getUTCFullYear() !== y || date.getUTCMonth() !== m - 1 || date.getUTCDate() !== d) return null;
    return date.getTime();
  }
  const timestamp = Date.parse(text);
  return Number.isFinite(timestamp) ? timestamp : null;
}

export function isGrantsGovEvidenceFresh(checkedAt, now = Date.now(), maxAgeMs = 24 * 60 * 60 * 1000) {
  const checked = Date.parse(String(checkedAt ?? ""));
  return Number.isFinite(checked) && Number.isFinite(now) && now >= checked && now - checked <= maxAgeMs;
}

export function evaluateGrantsGovStatus({
  stored,
  detail,
  searchHits,
  checkedAt = new Date().toISOString(),
  now = Date.now()
}) {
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

  const checked = Date.parse(String(checkedAt));
  if (!Number.isFinite(checked)) return unverified("invalid_check_time");
  if (!isGrantsGovEvidenceFresh(checkedAt, now)) return unverified("stale_or_future_check_time");

  const status = String(hit.oppStatus ?? "").trim().toLowerCase();
  if (!GRANTSGOV_STATUSES.includes(status)) return unverified("status_missing_or_unsupported");
  if (status !== "posted") {
    return {
      verification: "verified_not_open",
      isOpen: false,
      status,
      reason: status === "forecasted" ? "forecasted_not_yet_open" : "source_reports_not_open",
      checkedAt: new Date(checked).toISOString()
    };
  }

  const opensAt = parseGrantDate(hit.openDate, false);
  const closesAt = parseGrantDate(hit.closeDate, true);
  if (opensAt === null) return unverified("open_date_missing_or_invalid");
  if (closesAt === null) return unverified("close_date_missing_or_invalid");
  if (opensAt > now) {
    return { verification: "verified_not_open", isOpen: false, status, reason: "opening_date_future", checkedAt: new Date(checked).toISOString() };
  }
  if (closesAt < now) {
    return { verification: "verified_not_open", isOpen: false, status, reason: "deadline_elapsed", checkedAt: new Date(checked).toISOString() };
  }

  return { verification: "verified_open", isOpen: true, status, reason: "exact_identity_and_current_window_match", checkedAt: new Date(checked).toISOString() };
}
