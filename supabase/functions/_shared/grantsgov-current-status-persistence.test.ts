import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
  buildGrantsGovCurrentStatusPatch,
  GRANTSGOV_STATUS_FRESHNESS_MS,
  GRANTSGOV_STATUS_RETRY_BACKOFF_MS,
  shouldRefreshGrantsGovCurrentStatus,
  type GrantsGovCurrentStatusRow,
} from "./grantsgov-current-status-persistence.ts";
import type { GrantsGovAdapterResult } from "./grantsgov-readonly-api-adapter.ts";

const now = "2027-01-01T01:00:00.000Z";
const nowMs = Date.parse(now);
const base: GrantsGovCurrentStatusRow = {
  id: "app-1",
  source_record_id: "12345",
  title: "Public Research Award",
  source_verified: false,
  current_status_verification: "unverified",
  current_status_checked_at: "2026-12-25T00:00:00.000Z",
  match_explanation: { prior: "preserved" },
};

function result(status: "verified_open" | "verified_not_open" | "unverified"): GrantsGovAdapterResult {
  return {
    ok: true,
    result: {
      verification: status,
      sourceStatus: status === "verified_open" ? "posted" : status === "verified_not_open" ? "closed" : null,
      sourceOpenDate: "2026-12-01",
      sourceCloseDate: "2027-02-01",
      reason: "Official Grants.gov identity and status evidence.",
      checkedAt: now,
      sourceRevision: "12",
      identity: { id: "12345", opportunityNumber: "ABC-2027-01", title: "Public Research Award" },
    },
    evidence: {
      detailCapturedAt: now,
      searchCapturedAt: now,
      detailEndpoint: "https://api.grants.gov/v1/api/fetchOpportunity",
      searchEndpoint: "https://api.grants.gov/v1/api/search2",
    },
  };
}

Deno.test("stale, missing and future timestamps are eligible for refresh", () => {
  assertEquals(shouldRefreshGrantsGovCurrentStatus(base, nowMs), true);
  assertEquals(shouldRefreshGrantsGovCurrentStatus({ ...base, current_status_checked_at: null }, nowMs), true);
  assertEquals(shouldRefreshGrantsGovCurrentStatus({
    ...base, current_status_checked_at: new Date(nowMs + 60_000).toISOString(),
  }, nowMs), true);
});

Deno.test("a status checked inside the 24-hour freshness window is not refreshed", () => {
  const checked = new Date(nowMs - GRANTSGOV_STATUS_FRESHNESS_MS + 1).toISOString();
  assertEquals(shouldRefreshGrantsGovCurrentStatus({ ...base, current_status_checked_at: checked }, nowMs), false);
});

Deno.test("a verified-open result establishes source provenance and current status", () => {
  const patch = buildGrantsGovCurrentStatusPatch(base, result("verified_open"), now);
  assertEquals(patch.source_verified, true);
  assertEquals(patch.current_status_verification, "verified_open");
  assertEquals(patch.current_status_checked_at, now);
  const evidence = (patch.match_explanation as Record<string, any>).grantsgov_current_status_verification;
  assertEquals(evidence.source_status, "posted");
  assertEquals(evidence.source_revision, "12");
  assertEquals(evidence.method, "official_fetchOpportunity_and_search2_exact_identity");
});

Deno.test("a verified-not-open result remains source-verified but cannot pass the open gate", () => {
  const patch = buildGrantsGovCurrentStatusPatch(base, result("verified_not_open"), now);
  assertEquals(patch.source_verified, true);
  assertEquals(patch.current_status_verification, "verified_not_open");
  assertEquals(patch.current_status_checked_at, now);
});

Deno.test("inconclusive evidence never certifies source or refreshes the verified-status timestamp", () => {
  const patch = buildGrantsGovCurrentStatusPatch(base, result("unverified"), now);
  assertEquals(patch.source_verified, false);
  assertEquals(patch.current_status_verification, "unverified");
  assertEquals(patch.current_status_checked_at, base.current_status_checked_at);
  const evidence = (patch.match_explanation as Record<string, any>).grantsgov_current_status_verification;
  assertEquals(evidence.last_attempt_at, now);
  assertEquals(evidence.verified_at, null);
});

Deno.test("an API failure preserves prior provenance but demotes stale open status", () => {
  const previouslyOpen = {
    ...base,
    source_verified: true,
    current_status_verification: "verified_open",
  };
  const failure: GrantsGovAdapterResult = {
    ok: false,
    verification: "unverified",
    reason: "Grants.gov request timed out.",
    checkedAt: now,
  };
  const patch = buildGrantsGovCurrentStatusPatch(previouslyOpen, failure, now);
  assertEquals(patch.source_verified, true);
  assertEquals(patch.current_status_verification, "unverified");
  assertEquals(patch.current_status_checked_at, previouslyOpen.current_status_checked_at);
});

Deno.test("inconclusive attempts are retried only after the bounded backoff", () => {
  const explanation = {
    grantsgov_current_status_verification: {
      last_attempt_at: new Date(nowMs - 60_000).toISOString(),
    },
  };
  const recentlyAttempted = { ...base, match_explanation: explanation };
  assertEquals(shouldRefreshGrantsGovCurrentStatus(recentlyAttempted, nowMs), false);
  assertEquals(shouldRefreshGrantsGovCurrentStatus(
    recentlyAttempted,
    nowMs + GRANTSGOV_STATUS_RETRY_BACKOFF_MS,
  ), true);
});

Deno.test("prior evidence is preserved when the Grants.gov verification is added", () => {
  const patch = buildGrantsGovCurrentStatusPatch(base, result("verified_open"), now);
  assertEquals((patch.match_explanation as Record<string, unknown>).prior, "preserved");
});
