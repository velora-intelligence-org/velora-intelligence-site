import type { GrantsGovAdapterResult } from "./grantsgov-readonly-api-adapter.ts";

export const GRANTSGOV_STATUS_FRESHNESS_MS = 24 * 60 * 60 * 1000;
export const GRANTSGOV_STATUS_RETRY_BACKOFF_MS = 15 * 60 * 1000;

export type GrantsGovCurrentStatusRow = {
  id: string;
  source_record_id: string | null;
  title: string | null;
  source_verified: boolean | null;
  current_status_verification: string | null;
  current_status_checked_at: string | null;
  match_explanation: unknown;
};

function asRecord(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : {};
}

function validTime(value: unknown): number {
  if (typeof value !== "string" || !value.trim()) return NaN;
  return Date.parse(value);
}

export function shouldRefreshGrantsGovCurrentStatus(
  row: GrantsGovCurrentStatusRow,
  nowMs = Date.now(),
): boolean {
  const explanation = asRecord(row.match_explanation);
  const previousEvidence = asRecord(explanation.grantsgov_current_status_verification);
  const lastAttempt = validTime(previousEvidence.last_attempt_at);
  if (Number.isFinite(lastAttempt) && nowMs >= lastAttempt &&
      nowMs - lastAttempt < GRANTSGOV_STATUS_RETRY_BACKOFF_MS) return false;

  const checkedAt = validTime(row.current_status_checked_at);
  return !Number.isFinite(checkedAt) ||
    checkedAt > nowMs ||
    nowMs - checkedAt >= GRANTSGOV_STATUS_FRESHNESS_MS;
}

export function buildGrantsGovCurrentStatusPatch(
  row: GrantsGovCurrentStatusRow,
  verification: GrantsGovAdapterResult,
  attemptedAt: string,
): Record<string, unknown> {
  const prior = asRecord(row.match_explanation);
  const result = verification.ok ? verification.result : null;
  const status = result?.verification ?? "unverified";
  const conclusive = status === "verified_open" || status === "verified_not_open";
  const reason = result?.reason ?? (verification.ok ? "Status evidence was inconclusive." : verification.reason);
  const verifiedAt = result?.checkedAt ?? attemptedAt;

  const evidence = {
    provider: "Grants.gov",
    source: "Grants.gov Applicant Search API",
    method: "official_fetchOpportunity_and_search2_exact_identity",
    outcome: status,
    last_attempt_at: attemptedAt,
    verified_at: conclusive ? verifiedAt : null,
    source_record_id: String(row.source_record_id ?? ""),
    opportunity_number: result?.identity.opportunityNumber ?? null,
    matched_title: result?.identity.title ?? null,
    source_status: result?.sourceStatus ?? null,
    source_open_date: result?.sourceOpenDate ?? null,
    source_close_date: result?.sourceCloseDate ?? null,
    source_revision: result?.sourceRevision ?? null,
    detail_endpoint: verification.ok ? verification.evidence.detailEndpoint : null,
    search_endpoint: verification.ok ? verification.evidence.searchEndpoint : null,
    detail_captured_at: verification.ok ? verification.evidence.detailCapturedAt : null,
    search_captured_at: verification.ok ? verification.evidence.searchCapturedAt : null,
    reason,
    attribution: "This product uses the Grants.gov API but is not endorsed or certified by the U.S. Department of Health and Human Services.",
  };

  return {
    // A public listing is source-verified only after both official endpoints
    // identify the exact stored record and return a conclusive current status.
    source_verified: conclusive ? true : row.source_verified === true,
    current_status_verification: status,
    // This timestamp means conclusive status evidence, not merely an API attempt.
    // Failed/inconclusive attempts stay blocked and are retried after backoff.
    current_status_checked_at: conclusive ? verifiedAt : row.current_status_checked_at,
    match_explanation: {
      ...prior,
      grantsgov_current_status_verification: evidence,
    },
    updated_at: attemptedAt,
  };
}
