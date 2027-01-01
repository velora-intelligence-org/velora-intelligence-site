import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { verifyGrantsGovPayloads } from "./grantsgov-status-verifier.ts";

const stored = { id: "12345", opportunityNumber: "ABC-2026-01", title: "Research & Development  Award" };
const checkedAt = "2026-12-25T22:00:00.000Z";
const evidenceCapturedAt = "2026-12-25T21:59:00.000Z";

function payloads(status = "posted"): any {
  return {
    searchPayload: { errorcode: 0, data: { hitCount: 1, oppHits: [
      { id: 12345, number: stored.opportunityNumber, title: "Research & Development Award", oppStatus: status },
    ] } },
    detailPayload: { errorcode: 0, data: {
      id: 12345, opportunityNumber: stored.opportunityNumber,
      opportunityTitle: "Research & Development Award", revision: "7",
    } },
  };
}

function verify(overrides: Record<string, unknown> = {}) {
  return verifyGrantsGovPayloads({
    stored, checkedAt, evidenceCapturedAt, ...payloads(),
    ...overrides,
  } as Parameters<typeof verifyGrantsGovPayloads>[0]);
}

Deno.test("posted is verified_open only after both exact identity matches", () => {
  assertEquals(verify().verification, "verified_open");
});

Deno.test("posted opportunities with future or malformed open dates remain unverified", () => {
  const future = payloads();
  future.searchPayload.data.oppHits[0].openDate = "12/27/2026";
  assertEquals(verify({ searchPayload: future.searchPayload }).verification, "unverified");

  const malformed = payloads();
  malformed.searchPayload.data.oppHits[0].openDate = "02/31/2027";
  assertEquals(verify({ searchPayload: malformed.searchPayload }).verification, "unverified");

  const alreadyOpen = payloads();
  alreadyOpen.searchPayload.data.oppHits[0].openDate = "12/25/2026";
  assertEquals(verify({ searchPayload: alreadyOpen.searchPayload }).verification, "verified_open");
});

Deno.test("forecasted, closed, and archived are verified_not_open", () => {
  for (const status of ["forecasted", "closed", "archived"]) {
    const result = verifyGrantsGovPayloads({
      stored, checkedAt, evidenceCapturedAt, ...payloads(status),
    });
    assertEquals(result.verification, "verified_not_open");
    assertEquals(result.sourceStatus, status);
  }
});

Deno.test("duplicate exact opportunity numbers fail closed", () => {
  const p = payloads();
  p.searchPayload.data.oppHits.push({ ...p.searchPayload.data.oppHits[0] });
  assertEquals(verify({ searchPayload: p.searchPayload }).verification, "unverified");
});

Deno.test("changed Search2 or detail title fails closed", () => {
  const p = payloads();
  p.searchPayload.data.oppHits[0].title = "Different title";
  assertEquals(verify({ searchPayload: p.searchPayload }).verification, "unverified");
  const q = payloads();
  q.detailPayload.data.opportunityTitle = "Different title";
  assertEquals(verify({ detailPayload: q.detailPayload }).verification, "unverified");
});

Deno.test("missing status, malformed payloads, and API errors fail closed", () => {
  const p = payloads();
  delete p.searchPayload.data.oppHits[0].oppStatus;
  assertEquals(verify({ searchPayload: p.searchPayload }).verification, "unverified");
  assertEquals(verify({ searchPayload: { errorcode: 9 } }).verification, "unverified");
  assertEquals(verify({ detailPayload: { errorcode: 9 } }).verification, "unverified");
  assertEquals(verify({ searchPayload: { errorcode: 0, data: { hitCount: 1, oppHits: "bad" } } }).verification, "unverified");
});

Deno.test("stale and future-dated evidence fail closed", () => {
  assertEquals(verify({ evidenceCapturedAt: "2026-12-25T21:00:00.000Z" }).verification, "unverified");
  assertEquals(verify({ evidenceCapturedAt: "2026-12-25T22:01:00.000Z" }).verification, "unverified");
});

Deno.test("changed revision is retained as provenance, not treated as identity mismatch", () => {
  const p = payloads();
  p.detailPayload.data.revision = "8";
  const result = verify({ detailPayload: p.detailPayload });
  assertEquals(result.verification, "verified_open");
  assertEquals(result.sourceRevision, "8");
});


Deno.test("Grants.gov close dates are strictly parsed and elapsed or malformed posted records stay unverified", () => {
  const now = "2026-12-26T01:00:00.000Z";
  const base = {
    stored: { id: "12345", opportunityNumber: "ABC-2026-01", title: "Research & Development Award" },
    detailPayload: { errorcode: 0, data: { id: 12345, opportunityNumber: "ABC-2026-01", opportunityTitle: "Research & Development Award" } },
    evidenceCapturedAt: now,
    checkedAt: now,
  };
  const makeSearch = (closeDate: string) => ({
    errorcode: 0,
    data: { hitCount: 1, oppHits: [{ id: 12345, number: "ABC-2026-01", title: "Research & Development Award", oppStatus: "posted", closeDate }] },
  });
  const expired = verifyGrantsGovPayloads({ ...base, searchPayload: makeSearch("12/25/2026") });
  const malformed = verifyGrantsGovPayloads({ ...base, searchPayload: makeSearch("02/31/2027") });
  const future = verifyGrantsGovPayloads({ ...base, searchPayload: makeSearch("2027-02-28") });
  if (expired.verification !== "unverified" || malformed.verification !== "unverified" || future.verification !== "verified_open") {
    throw new Error("Grants.gov close-date classification was not fail-closed: " + JSON.stringify({ expired, malformed, future }));
  }
});
