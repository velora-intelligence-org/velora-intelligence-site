import { assertEquals } from "jsr:@std/assert@1";
import {
  classifySectorOpportunityCurrentStatus,
  SECTOR_CURRENT_STATUS_METHOD,
  SECTOR_STATUS_FRESHNESS_MS,
  SECTOR_STATUS_RETRY_BACKOFF_MS,
  shouldRefreshSectorOpportunityStatus,
} from "./sector-current-status-evidence.ts";

const now = Date.parse("2027-01-01T12:00:00.000Z");

Deno.test("reachability and title match alone remain unverified", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Senior Analyst Role. The page is available.",
    deadlineAt: "2027-02-01T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "unverified");
});

Deno.test("generic open phrases plus future deadlines are diagnostic, not record-level status", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Senior Analyst Role. Applications are open. Apply now.",
    deadlineAt: "2027-02-01T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "unverified");
  assertEquals(result.openSignals.includes("applications are open"), true);
  assertEquals(result.hasFutureDeadline, true);
});

Deno.test("generic call-to-action plus recent publication cannot verify an undated listing", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Senior Analyst Role. Apply now.",
    publishedAt: "2026-12-20T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "unverified");
  assertEquals(result.hasRecentPublication, true);
});

Deno.test("a past or malformed deadline remains unverified", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Senior Analyst Role. Apply now.",
    deadlineAt: "2026-12-31T00:00:00.000Z",
    publishedAt: "2026-12-31T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "unverified");
});

Deno.test("generic closure phrases are diagnostic and do not close an individual record", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: true, pageText: "Applications are open. This position has been filled.",
    deadlineAt: "2027-02-01T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "unverified");
  assertEquals(result.closureSignals.includes("position has been filled"), true);
});

Deno.test("title mismatch never establishes current status", () => {
  const result = classifySectorOpportunityCurrentStatus({
    titleMatch: false, pageText: "Applications are open. Apply now.",
    deadlineAt: "2027-02-01T00:00:00.000Z", nowMs: now,
  });
  assertEquals(result.verification, "unverified");
});

Deno.test("unverified records use a 15-minute retry backoff", () => {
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
});

Deno.test("legacy generic verified statuses are immediately rechecked and downgraded", () => {
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: "2027-01-01T11:00:00.000Z",
    currentStatus: "verified_open",
    currentStatusCheckedAt: "2027-01-01T11:00:00.000Z",
    currentStatusMethod: SECTOR_CURRENT_STATUS_METHOD,
  }, now), true);
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: "2027-01-01T11:00:00.000Z",
    currentStatus: "verified_not_open",
    currentStatusCheckedAt: "2027-01-01T11:00:00.000Z",
    currentStatusMethod: SECTOR_CURRENT_STATUS_METHOD,
  }, now), true);
});

Deno.test("source-specific verifier decisions are never overwritten by generic page checks", () => {
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: "2027-01-01T11:00:00.000Z",
    currentStatus: "verified_open",
    currentStatusCheckedAt: "2026-12-30T00:00:00.000Z",
    currentStatusMethod: "Grants.gov official Search2 + fetchOpportunity",
  }, now), false);
});

Deno.test("source-specific decisions are preserved even when their timestamps are old", () => {
  assertEquals(shouldRefreshSectorOpportunityStatus({
    sourceCheckedAt: "2027-01-01T11:00:00.000Z",
    currentStatus: "verified_open",
    currentStatusCheckedAt: new Date(now - SECTOR_STATUS_FRESHNESS_MS - 1).toISOString(),
    currentStatusMethod: "CanadaBuys official tender status",
  }, now), false);
});
