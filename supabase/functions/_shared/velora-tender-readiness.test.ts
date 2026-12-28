import { assessTenderReadiness } from "./velora-tender-readiness.js";

const now = new Date("2026-12-28T12:00:00.000Z");
const complete = {
  source_verified: true,
  current_status_verification: "verified_open",
  current_status_checked_at: "2026-12-28T10:00:00.000Z",
  deadline_at: "2027-01-10T12:00:00.000Z",
  source_url: "https://buyer.example/tender/123",
  submission_url: "https://portal.example/bids/123",
  submission_route: "Official eTender portal",
  buyer_or_counterparty: "Example Public Buyer",
  eligibility_status: "eligible_verified",
  supplier_capability_verified: true,
  required_documents_complete: true,
  bid_security_confirmed: true,
};

Deno.test("supplier claims cannot clear the database reviewer-authority blocker", () => {
  const result = assessTenderReadiness(complete, { now });
  if (result.status !== "blocked_pending_evidence") throw new Error("Tender must remain blocked until reviewer authority is database-enforced");
  if (!result.blockers.some((x) => x.includes("database-enforced reviewer evidence"))) throw new Error("Missing trusted reviewer evidence must be explicit");
  if (result.canSubmit !== false) throw new Error("Readiness must never authorize submission");
});

Deno.test("expired tender is blocked even when its source status still says verified open", () => {
  const result = assessTenderReadiness({ ...complete, deadline_at: "2026-12-27T23:59:00Z" }, { now });
  if (!result.blockers.some((x) => x.includes("deadline has passed"))) throw new Error("Expired deadline must block readiness");
});

Deno.test("generic CSV source without a specific portal route is not bid-ready", () => {
  const result = assessTenderReadiness({ ...complete, source_url: "https://canadabuys.canada.ca/opendata/pub/openTenderNotice.csv", submission_url: null, submission_route: null }, { now });
  if (!result.blockers.some((x) => x.includes("submission route"))) throw new Error("Missing tender-specific submission route must block readiness");
});

Deno.test("unknown eligibility, missing buyer and absent supplier evidence block readiness", () => {
  const result = assessTenderReadiness({ ...complete, eligibility_status: "unknown", buyer_or_counterparty: null, supplier_capability_verified: false, required_documents_complete: false, bid_security_confirmed: false }, { now });
  for (const term of ["eligibility", "Buyer", "capability", "documents", "security"]) {
    if (!result.blockers.some((x) => x.toLowerCase().includes(term.toLowerCase()))) throw new Error("Expected blocker for " + term);
  }
});

Deno.test("stale, future-dated and missing status checks block readiness", () => {
  for (const checked of ["2026-12-01T00:00:00Z", "2026-12-29T00:00:00Z", null]) {
    const result = assessTenderReadiness({ ...complete, current_status_checked_at: checked }, { now });
    if (!result.blockers.some((x) => x.includes("stale"))) throw new Error("Status check must be fresh and non-future");
  }
});

Deno.test("unknown or incomplete source and route evidence fails closed", () => {
  const result = assessTenderReadiness({ ...complete, source_verified: false, current_status_verification: "unverified", source_url: "http://insecure.example", submission_url: "javascript:alert(1)" }, { now });
  if (result.status !== "blocked_pending_evidence" || result.blockers.length < 4) throw new Error("Incomplete source and route evidence must block readiness");
});
