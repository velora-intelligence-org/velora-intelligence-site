import { assertEquals } from "jsr:@std/assert@1";
import {
  classifySectorOpportunityCurrentStatus,
  SECTOR_CURRENT_STATUS_METHOD,
  SECTOR_STATUS_FRESHNESS_MS,
  SECTOR_STATUS_RETRY_BACKOFF_MS,
  shouldRefreshSectorOpportunityStatus,
} from "./sector-current-status-evidence.ts";

const now = Date.parse("2027-01-01T12:00:00.000Z");

Deno.test("reachability and exact title without an explicit open signal never establish verified_open", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Senior Analyst Role. The page is available.",
    deadlineAt: "2027-02-01T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "unverified");
});

Deno.test("explicit open signal plus future deadline establishes verified_open", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Senior Analyst Role. Applications are open. Apply now.",
    deadlineAt: "2027-02-01T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "verified_open");
  assertEquals(result.openSignals.includes("applications are open"), true);
  assertEquals(result.hasFutureDeadline, true);
});

Deno.test("explicit open signal plus recent publication can verify a job without a deadline", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Senior Analyst Role. Apply now.",
    publishedAt: "2026-12-20T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "verified_open");
  assertEquals(result.hasRecentPublication, true);
});

Deno.test("a past or malformed deadline cannot be rescued by a recent publication date", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Senior Analyst Role. Apply now.",
    deadlineAt: "2026-12-31T00:00:00.000Z",
    publishedAt: "2026-12-31T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "unverified");
});

Deno.test("closure signals override positive open signals", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Applications are open. This position has been filled.",
    deadlineAt: "2027-02-01T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "verified_not_open");
  assertEquals(result.closureSignals.includes("position has been filled"), true);
});

Deno.test("title mismatch never establishes current status", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: false, pageText: "Applications are open. Apply now.",
    deadlineAt: "2027-02-01T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "unverified");
});

Deno.test("unverified records use a 15-minute retry backoff and generic verified status refreshes after 24 hours", () => {
  const attempt = "2027-01-01T11:55:00.000Z";
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: attempt, currentStatus: "unverified", currentStatusCheckedAt: null,
  }, now), false);
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: attempt, currentStatus: "unverified", currentStatusCheckedAt: null,
  }, now + SECTOR_STATUS_RETRY_BACKOFF_MS + 1), true);
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: attempt, currentStatus: "unverified", currentStatusCheckedAt: attempt,
  }, now), false);
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: attempt, currentStatus: "unverified", currentStatusCheckedAt: attempt,
  }, now + SECTOR_STATUS_RETRY_BACKOFF_MS + 1), true);
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: "2027-01-01T11:00:00.000Z",
    currentStatus: "verified_open",
    currentStatusCheckedAt: "2027-01-01T00:00:00.000Z",
    currentStatusMethod: SECTOR_CURRENT_STATUS_METHOD,
  }, now), false);
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: "2027-01-01T11:00:00.000Z",
    currentStatus: "verified_open",
    currentStatusCheckedAt: new Date(now - SECTOR_STATUS_FRESHNESS_MS - 1).toISOString(),
    currentStatusMethod: SECTOR_CURRENT_STATUS_METHOD,
  }, now), true);
});

Deno.test("source-specific verifier decisions are not overwritten by the generic page verifier", () => {
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: "2027-01-01T11:00:00.000Z",
    currentStatus: "verified_open",
    currentStatusCheckedAt: "2026-12-30T00:00:00.000Z",
    currentStatusMethod: "Grants.gov official Search2 + fetchOpportunity",
  }, now), false);
});
