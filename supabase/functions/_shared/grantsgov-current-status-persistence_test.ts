import { assertEquals } from "jsr:@std/assert@1";
import {
  GRANTSGOV_STATUS_FRESHNESS_MS,
  GRANTSGOV_STATUS_RETRY_BACKOFF_MS,
  buildGrantsGovCurrentStatusPatch,
  shouldRefreshGrantsGovCurrentStatus,
  type GrantsGovCurrentStatusRow,
} from "./grantsgov-current-status-persistence.ts";
import type { GrantsGovAdapterResult } from "./grantsgov-readonly-api-adapter.ts";

const now = Date.parse("2027-01-02T12:00:00.000Z");
const attemptedAt = new Date(now).toISOString();
const checkedAt = new Date(now - 2 * GRANTSGOV_STATUS_FRESHNESS_MS).toISOString();

function row(overrides: Partial<GrantsGovCurrentStatusRow> = {}): GrantsGovCurrentStatusRow {
  return {
    id: "opportunity-row-1",
    source_record_id: "123456",
    title: "Example opportunity",
    source_verified: false,
    current_status_verification: "unverified",
    current_status_checked_at: checkedAt,
    match_explanation: {},
    ...overrides,
  };
}

function conclusive(verification: "verified_open" | "verified_not_open"): GrantsGovAdapterResult {
  return {
    ok: true,
    result: {
      verification,
      sourceStatus: verification === "verified_open" ? "posted" : "closed",
      sourceOpenDate: "2027-01-01",
      sourceCloseDate: "2027-02-01",
      reason: "Exact official record identity and status matched.",
      checkedAt: attemptedAt,
      sourceRevision: "rev-7",
      identity: { id: "123456", opportunityNumber: "ABC-123", title: "Example opportunity" },
    },
    evidence: {
      detailCapturedAt: attemptedAt,
      searchCapturedAt: attemptedAt,
      detailEndpoint: "https://api.grants.gov/v1/api/fetchOpportunity",
      searchEndpoint: "https://api.grants.gov/v1/api/search2",
    },
  };
}

Deno.test("fresh conclusive evidence is not refreshed before the 24-hour boundary", () => {
  const fresh = row({ current_status_checked_at: new Date(now - GRANTSGOV_STATUS_FRESHNESS_MS + 1).toISOString() });
  assertEquals(shouldRefreshGrantsGovCurrentStatus(fresh, now), false);
});

Deno.test("stale, missing and future current-status timestamps are eligible for refresh", () => {
  assertEquals(shouldRefreshGrantsGovCurrentStatus(row(), now), true);
  assertEquals(shouldRefreshGrantsGovCurrentStatus(row({ current_status_checked_at: null }), now), true);
  assertEquals(shouldRefreshGrantsGovCurrentStatus(row({ current_status_checked_at: new Date(now + 60_000).toISOString() }), now), true);
});

Deno.test("recent failed attempts enforce the retry backoff without changing evidence freshness", () => {
  const recentAttempt = new Date(now - GRANTSGOV_STATUS_RETRY_BACKOFF_MS + 1).toISOString();
  const candidate = row({
    match_explanation: { grantsgov_current_status_verification: { last_attempt_at: recentAttempt } },
  });
  assertEquals(shouldRefreshGrantsGovCurrentStatus(candidate, now), false);
});

Deno.test("inconclusive attempts never promote a record or refresh its conclusive-evidence timestamp", () => {
  const original = row({ current_status_checked_at: checkedAt, source_verified: false });
  const result: GrantsGovAdapterResult = {
    ok: false,
    verification: "unverified",
    reason: "Publisher response was inconclusive.",
    checkedAt: attemptedAt,
  };
  const patch = buildGrantsGovCurrentStatusPatch(original, result, attemptedAt);
  assertEquals(patch.source_verified, false);
  assertEquals(patch.current_status_verification, "unverified");
  assertEquals(patch.current_status_checked_at, checkedAt);
  const evidence = (patch.match_explanation as Record<string, Record<string, unknown>>)
    .grantsgov_current_status_verification;
  assertEquals(evidence.last_attempt_at, attemptedAt);
  assertEquals(evidence.verified_at, null);
});

Deno.test("conclusive open and closed evidence promotes source verification and records the evidence timestamp", () => {
  for (const status of ["verified_open", "verified_not_open"] as const) {
    const patch = buildGrantsGovCurrentStatusPatch(row(), conclusive(status), attemptedAt);
    assertEquals(patch.source_verified, true);
    assertEquals(patch.current_status_verification, status);
    assertEquals(patch.current_status_checked_at, attemptedAt);
  }
});

Deno.test("inconclusive rechecks do not revoke an already verified source identity", () => {
  const original = row({ source_verified: true });
  const result: GrantsGovAdapterResult = {
    ok: false,
    verification: "unverified",
    reason: "Temporary API failure.",
    checkedAt: attemptedAt,
  };
  const patch = buildGrantsGovCurrentStatusPatch(original, result, attemptedAt);
  assertEquals(patch.source_verified, true);
  assertEquals(patch.current_status_checked_at, checkedAt);
});
