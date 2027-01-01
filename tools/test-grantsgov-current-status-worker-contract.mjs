import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync("supabase/functions/velora-grantsgov-current-status-worker/index.ts", "utf8");
const core = readFileSync("supabase/functions/_shared/grantsgov-current-status-persistence.ts", "utf8");
const stagingWorkflow = readFileSync(".github/workflows/grantsgov-staging-contract.yml", "utf8");

test("exact source-rights and permitted-field preflight occurs before publisher requests", () => {
  const preflight = source.indexOf("sector_source_registry");
  const request = source.indexOf("const verification = await verifyOneGrantsGovSourceRecord");
  assert.ok(preflight >= 0 && request > preflight);
  assert.match(source, /permission\?\.enabled !== true/);
  assert.match(source, /permission\?\.rights_status !== "open_data"/);
  assert.match(source, /permission\?\.health_status !== "healthy"/);
  assert.match(source, /permission\?\.access_mode !== "public_no_key"/);
  assert.match(source, /permission\?\.terms_url !== SOURCE_TERMS_URL/);
  assert.match(source, /REQUIRED_FIELDS = \["id", "number", "title", "oppStatus", "openDate", "closeDate"\]/);
});

test("worker is bounded, sequential and defaults to no database writes", () => {
  assert.match(source, /MAX_RECORDS = 3/);
  assert.match(source, /const commit = body\.commit === true/);
  assert.match(source, /for \(const row of candidates/);
  assert.match(source, /mode: commit \?/);
  assert.match(source, /maximumRecords: MAX_RECORDS/);
  assert.doesNotMatch(source, /cron\.schedule|application_preparation_jobs|job_applications/);
});

test("persistence uses compare-and-swap and does not release queues or submit applications", () => {
  assert.match(source, /\.update\(patch\)/);
  assert.match(source, /\.eq\("current_status_verification", row\.current_status_verification\)/);
  assert.match(source, /\.eq\("current_status_checked_at", row\.current_status_checked_at\)/);
  assert.match(source, /\.eq\("source_verified", row\.source_verified\)/);
  assert.doesNotMatch(source, /\.from\("application_preparation_jobs"\)|\.from\("job_applications"\)|submitApplication|autoSubmit/);
});

test("only conclusive publisher status refreshes the current-status timestamp", () => {
  assert.match(core, /const conclusive = status === "verified_open" \|\| status === "verified_not_open"/);
  assert.match(core, /current_status_checked_at: conclusive \? verifiedAt : row\.current_status_checked_at/);
  assert.match(core, /source_verified: conclusive \? true : row\.source_verified === true/);
  assert.match(core, /GRANTSGOV_STATUS_RETRY_BACKOFF_MS/);
});

test("Grants.gov attribution is preserved with the verification evidence", () => {
  assert.match(core, /This product uses the Grants\.gov API but is not endorsed or certified/);
});

test("official live staging contract stays outside the offline Node test glob", () => {
  assert.match(stagingWorkflow, /deno run .*tools\/grantsgov-staging-contract\.mjs/);
  assert.doesNotMatch(stagingWorkflow, /tools\/test-grantsgov-staging-contract\.mjs/);
});
