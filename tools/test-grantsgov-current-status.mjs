import test from "node:test";
import assert from "node:assert/strict";
import {
  evaluateGrantsGovStatus,
  isGrantsGovEvidenceFresh,
  normalizeOpportunityTitle
} from "./grantsgov-current-status.mjs";

const now = Date.parse("2026-12-28T23:00:00.000Z");
const checkedAt = "2026-12-28T22:30:00.000Z";
const stored = {
  source_record_id: "289999",
  opportunity_number: "TEST-PTS-20231011-OPP1",
  title: "Test-PTS-20231011-Opp1 title!"
};
const detail = {
  id: 289999,
  opportunityNumber: "TEST-PTS-20231011-OPP1",
  opportunityTitle: "Test-PTS-20231011-Opp1 title!"
};
const hit = (oppStatus = "posted", overrides = {}) => ({
  id: "289999",
  number: "TEST-PTS-20231011-OPP1",
  title: "Test-PTS-20231011-Opp1 title!",
  oppStatus,
  openDate: "12/01/2026",
  closeDate: "12/30/2026",
  ...overrides
});
const evaluate = (overrides = {}) => evaluateGrantsGovStatus({
  stored, detail, searchHits: [hit()], checkedAt, now, ...overrides
});

test("normalizes Unicode, punctuation and whitespace without weakening identity", () => {
  assert.equal(normalizeOpportunityTitle("  Café—Funding: 2026! "), "café funding 2026");
});

test("only a fully matched posted record inside its current date window is verified open", () => {
  const result = evaluate();
  assert.equal(result.verification, "verified_open");
  assert.equal(result.isOpen, true);
  assert.equal(result.status, "posted");
});

for (const status of ["forecasted", "closed", "archived"]) {
  test(status + " is verified-not-open, never verified-open", () => {
    const result = evaluate({ searchHits: [hit(status)] });
    assert.equal(result.verification, "verified_not_open");
    assert.equal(result.isOpen, false);
    assert.equal(result.status, status);
  });
}

test("a posted record with an elapsed deadline is not open", () => {
  const result = evaluate({ searchHits: [hit("posted", { closeDate: "12/27/2026" })] });
  assert.equal(result.verification, "verified_not_open");
  assert.equal(result.reason, "deadline_elapsed");
});

test("a posted record with a future opening date is not open", () => {
  const result = evaluate({ searchHits: [hit("posted", { openDate: "12/29/2026" })] });
  assert.equal(result.verification, "verified_not_open");
  assert.equal(result.reason, "opening_date_future");
});

test("an inverted source date window remains unverified", () => {\n  const result = evaluate({ searchHits: [hit("posted", { openDate: "12/30/2026", closeDate: "12/29/2026" })] });\n  assert.equal(result.verification, "unverified");\n  assert.equal(result.reason, "invalid_date_window");\n});\n\ntest("missing or malformed opening and closing dates remain unverified", () => {
  assert.equal(evaluate({ searchHits: [hit("posted", { closeDate: "" })] }).reason, "close_date_missing_or_invalid");
  assert.equal(evaluate({ searchHits: [hit("posted", { openDate: "99/99/2026" })] }).reason, "open_date_missing_or_invalid");
});

test("duplicate exact opportunity numbers remain unverified", () => {
  assert.equal(evaluate({ searchHits: [hit(), hit()] }).reason, "duplicate_opportunity_number");
});

test("changed detail title or revision identity remains unverified", () => {
  assert.equal(evaluate({ detail: { ...detail, opportunityTitle: "Revised title" } }).reason, "detail_identity_mismatch");
  assert.equal(evaluate({ detail: { ...detail, id: 289998 } }).reason, "detail_identity_mismatch");
});

test("search hit must match stored ID and title, not just opportunity number", () => {
  assert.equal(evaluate({ searchHits: [{ ...hit(), id: "999999" }] }).reason, "search_identity_mismatch");
  assert.equal(evaluate({ searchHits: [{ ...hit(), title: "Different title" }] }).reason, "search_identity_mismatch");
});

test("missing, unsupported and ambiguous status evidence remains unverified", () => {
  assert.equal(evaluate({ searchHits: [{ ...hit(), oppStatus: undefined }] }).reason, "status_missing_or_unsupported");
  assert.equal(evaluate({ searchHits: [{ ...hit(), oppStatus: "pending" }] }).reason, "status_missing_or_unsupported");
  assert.equal(evaluate({ searchHits: [] }).reason, "search_match_missing");
});

test("incomplete stored or detail identity remains unverified", () => {
  assert.equal(evaluate({ stored: { ...stored, opportunity_number: "" } }).reason, "stored_identity_incomplete");
  assert.equal(evaluate({ detail: { id: 289999 } }).reason, "detail_identity_incomplete");
  assert.equal(evaluate({ detail: null }).reason, "malformed_evidence");
});

test("malformed check time remains unverified", () => {
  assert.equal(evaluate({ checkedAt: "not-a-date" }).reason, "invalid_check_time");
});

test("stale and future evidence timestamps are rejected deterministically", () => {
  assert.equal(evaluate({ checkedAt: "2026-12-27T22:00:00.000Z" }).reason, "stale_or_future_check_time");
  assert.equal(evaluate({ checkedAt: "2026-12-28T23:01:00.000Z" }).reason, "stale_or_future_check_time");
});

test("freshness helper rejects stale, future and malformed timestamps", () => {
  assert.equal(isGrantsGovEvidenceFresh("2026-12-28T22:00:00.000Z", now), true);
  assert.equal(isGrantsGovEvidenceFresh("2026-12-27T22:00:00.000Z", now), false);
  assert.equal(isGrantsGovEvidenceFresh("2026-12-28T23:01:00.000Z", now), false);
  assert.equal(isGrantsGovEvidenceFresh("bad", now), false);
});
