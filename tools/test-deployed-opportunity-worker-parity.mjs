import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const read = (p) => readFileSync(new URL("../" + p, import.meta.url), "utf8");
const eligibility = read("supabase/functions/velora-grantsgov-eligibility-retry/index.ts");
const status = read("supabase/functions/velora-grantsgov-status-reconciler/index.ts");
const etenders = read("supabase/functions/velora-south-africa-etenders-discovery/index.ts");
const config = read("supabase/config.toml");

for (const [name, source] of [["eligibility retry", eligibility], ["status reconciler", status], ["South Africa eTenders", etenders]]) {
  assert.match(source, /auth:\s*"secret:velora_scheduler"/, name + " must authenticate using the scheduler secret");
  assert.match(source, /req\.method !== "POST"/, name + " must reject non-POST requests");
  assert.match(source, /assertScheduledSourceAllowed/, name + " must enforce exact source registry rights before fetching");
  assert.match(source, /recordScheduledSourcePreflightFailure/, name + " must record blocked source-rights attempts");
}
assert.match(config, /\[functions\.velora-grantsgov-eligibility-retry\]\s*verify_jwt = false/);
assert.match(config, /\[functions\.velora-grantsgov-status-reconciler\]\s*verify_jwt = false/);
assert.match(config, /\[functions\.velora-south-africa-etenders-discovery\]\s*verify_jwt = false/);

assert.match(eligibility, /const dryRun = body\.dry_run !== false/);
assert.match(eligibility, /const DETAIL_SOURCE = "Grants\.gov Opportunity Detail API"/);
assert.match(eligibility, /DETAIL_REQUIRED_FIELDS/);
assert.ok(eligibility.indexOf("registryId = await assertScheduledSourceAllowed") < eligibility.indexOf("fetchDetail(id)"), "detail source permission must be checked before the provider request");
assert.match(eligibility, /source_registry_id: registryId/);
assert.match(eligibility, /officialId === id && officialNumber\.toLowerCase\(\) === expectedNumber\.toLowerCase\(\) && norm\(officialTitle\) === norm\(expectedTitle\)/);
assert.match(eligibility, /eligibility_status:\s*"unassessed"/);
assert.match(eligibility, /Foreign applicant eligibility and all conditions remain unverified/);
assert.doesNotMatch(eligibility, /current_status_verification\s*:/);

assert.match(status, /const dryRun = body\.dry_run !== false/);
assert.match(status, /REQUIRED_FIELDS = \["opportunity_id", "number", "title", "oppStatus", "open_date", "close_date"\]/);
assert.ok(status.indexOf("registryId = await assertScheduledSourceAllowed") < status.indexOf("searchByNumber(opportunityNumber)"), "status source permission must be checked before search2 request");
assert.match(status, /source_registry_id: registryId/);
assert.match(status, /text\(hit\.id\) === opportunityId/);
assert.match(status, /normalize\(hit\.number\) === normalize\(opportunityNumber\)/);
assert.match(status, /normalize\(matched\.title\) === normalize\(record\.title\)/);
assert.match(status, /sourceStatus === "posted" && datesInRange && dateOrderValid/);
assert.match(status, /sourceStatus === "forecasted"/);
assert.match(status, /freshnessCutoff = new Date\(Date\.now\(\) - 24 \* 60 \* 60 \* 1000\)/);
assert.match(status, /current_status_checked_at\.lt\.\$\{freshnessCutoff\}/);
assert.match(status, /current_status_checked_at\.gt\.\$\{checkedNow\}/);
assert.match(status, /record\.current_status_verification/);
assert.match(status, /record\.current_status_checked_at/);
assert.doesNotMatch(status, /\.eq\("current_status_verification", "unverified"\)/);
assert.match(status, /current_status_checked_at: verification === "unverified" \? null : checkedAt/, "inconclusive and transient status checks must remain retryable");
assert.match(status, /const writeFailures = outcomes\.filter\(\(x\) => x\.outcome === "write_failed"\)\.length/);
assert.match(status, /ok: writeFailures === 0 && requestErrors === 0/);
assert.match(status, /write_failures: writeFailures/);

assert.match(etenders, /source_verified:\s*false/);
assert.match(etenders, /eligibility_status:\s*"unknown"/);
assert.match(etenders, /eligibility_verified:\s*false, current_open_status_verified:\s*false/);
assert.match(etenders, /review_required:\s*true/);
assert.match(etenders, /ignoreDuplicates:\s*true/);
assert.match(etenders, /fetchOcdsJson\(url\)/);
assert.match(etenders, /REQUIRED_FIELDS/);
assert.ok(etenders.indexOf("registryId = await assertScheduledSourceAllowed") < etenders.indexOf("fetchOcdsJson(url)"), "eTenders source permission must be checked before any page request");
assert.match(etenders, /source_registry_id: registryId/);
assert.doesNotMatch(etenders, /sector_source_registry/ , "importer must not create or self-certify source registry entries");
assert.match(etenders, /completionError/);
assert.match(etenders, /failureRecordError/);
console.log("Deployed opportunity worker parity contracts passed.");
