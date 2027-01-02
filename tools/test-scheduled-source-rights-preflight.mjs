import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const helper = read("supabase/functions/_shared/source-rights-preflight.ts");
const migration = read("supabase/migrations/20261226230000_enforce_scheduled_source_rights_preflight.sql");
const reservationMigration = read("supabase/migrations/20261227234500_atomic_source_ingestion_reservations.sql");
const reset = read("supabase/migrations/20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql");
const health = read("supabase/functions/velora-source-registry-health-check/index.ts");
const verifier = read("supabase/functions/velora-sector-opportunity-source-verifier/index.ts");
const grantsgov = read("supabase/functions/velora-scheduled-grantsgov-discovery/index.ts");
const grantsgovDetails = read("supabase/functions/velora-grantsgov-detail-enrichment/index.ts");
const sqlTest = read("supabase/tests/opportunity_verification_write_guards_test.sql");

const importers = [
  ["Grants.gov discovery", "supabase/functions/velora-scheduled-grantsgov-discovery/index.ts", "const page = await searchPage(start)"],
  ["TED discovery", "supabase/functions/velora-scheduled-ted-discovery/index.ts", "const response = await fetch(API"],
  ["USTDA discovery", "supabase/functions/velora-scheduled-ustda-discovery/index.ts", "const response=await fetch(FEED_URL"],
  ["AfDB project procurement", "supabase/functions/velora-afdb-procurement-import/index.ts", "const response=await fetch(FEED_URL"],
  ["AfDB corporate solicitations", "supabase/functions/velora-afdb-corporate-solicitations-import/index.ts", "const response=await fetch(FEED_URL"],
  ["Grants.gov detail enrichment", "supabase/functions/velora-grantsgov-detail-enrichment/index.ts", "const { data: pending, error: pendingError }"],
  ["Sector opportunity source verifier", "supabase/functions/velora-sector-opportunity-source-verifier/index.ts", "const response = await fetcher(url.toString()"],
  ["KADPPA OC4IDS importer", "supabase/functions/velora-kadppa-open-data-import/index.ts", "const response=await fetch(endpoint"],
  ["Scheduled World Bank discovery", "supabase/functions/velora-scheduled-worldbank-discovery/index.ts", "const response=await fetch(API_BASE+"],
  ["TED procurement importer", "supabase/functions/velora-ted-procurement-import/index.ts", "const response=await fetch(API"],
  ["World Bank procurement importer", "supabase/functions/velora-worldbank-procurement-import/index.ts", "const response=await fetch(API"],
  ["USTDA public feed importer", "supabase/functions/velora-public-feed-import/index.ts", "const response = await fetch(FEED_URL"],
  ["Scheduled remote-work discovery", "supabase/functions/velora-scheduled-remote-work-discovery/index.ts", "get(\"Himalayas\",sourceUrl"],
  ["Freelance opportunity importer", "supabase/functions/velora-freelance-opportunity-import/index.ts", 'get("Himalayas",sourceUrl']
];

assert.match(helper, /velora_reserve_source_ingestion/);
assert.match(helper, /p_organization_id/);
assert.match(helper, /p_source_name/);
assert.match(helper, /p_source_url/);
assert.match(helper, /p_required_fields/);
assert.doesNotMatch(helper, /error\.message/, "source reservation errors must not expose database details");
assert.match(helper, /SOURCE_RESERVATION_DENIED/, "source reservation failures use a bounded error code");
assert.match(migration, /security definer/i);
assert.match(migration, /coalesce\(auth\.role\(\), ''\) <> 'service_role'/);
assert.match(migration, /s\.enabled is true/);
assert.match(migration, /s\.rights_status in \('open_data', 'permission_granted', 'licensed'\)/);
assert.match(migration, /s\.access_mode = 'public_no_key'/);
assert.match(migration, /s\.health_status = 'healthy'/);
assert.match(migration, /s\.permitted_fields @> p_required_fields/);
assert.match(migration, /s\.last_checked_at >= now\(\) - interval '7 days'/);
assert.match(migration, /nullif\(trim\(s\.rate_limit_policy\), ''\) is not null/);
assert.match(migration, /sector_source_runs/);
assert.match(migration, /make_interval\(mins => greatest\(coalesce\(s\.refresh_interval_minutes, 60\), 1\)\)/);

assert.match(reservationMigration, /pg_advisory_xact_lock/);
assert.match(reservationMigration, /sector_source_ingestion_reservations/);
assert.ok(reservationMigration.includes("on conflict (source_registry_id) do update"));
assert.ok(reservationMigration.includes("reserved_until <= now()"));
assert.ok(reservationMigration.includes("grant execute on function public.velora_reserve_source_ingestion"));
assert.match(reset, /set enabled = false,/);
assert.match(sqlTest, /FAIL: missing source row passed preflight/);
assert.match(sqlTest, /FAIL: disabled source passed preflight/);
assert.match(sqlTest, /FAIL: manual-only source passed preflight/);
assert.match(sqlTest, /FAIL: empty-scope source passed preflight/);
assert.match(sqlTest, /FAIL: authenticated user executed service-only source preflight/);

for (const [name, path, beforeMarker] of importers) {
  const source = read(path);
  assert.match(source, /assertScheduledSourceAllowed/ , name + " must import the shared preflight");
  const gate = source.search(/assertScheduledSourceAllowed\(\s*(?:db|row\.db|registryDb)\s*,/);
  const marker = source.indexOf(beforeMarker);
  assert.ok(gate >= 0 && marker >= 0 && gate < marker, name + " must gate before publisher fetch or downstream opportunity query");
  assert.doesNotMatch(source, /from\(["']sector_source_registry["']\)\.(?:upsert|update|insert)/,
    name + " must not self-create, self-enable, or self-mark source health");
}

assert.match(grantsgov, /\["opportunity_id", "title", "agency", "open_date", "close_date"\]/);
assert.doesNotMatch(grantsgov, /hit\.(?:oppStatus|alnist|number|docType)/);
assert.doesNotMatch(grantsgov, /hit\.agencyCode/);
assert.match(grantsgovDetails, /const DETAIL_SOURCE = "Grants\.gov Opportunity Detail API"/);
assert.match(grantsgovDetails, /assertScheduledSourceAllowed\(db, ORG_ID, DETAIL_SOURCE, DETAIL_API, \[\.\.\.DETAIL_REQUIRED_FIELDS\]\)/);
assert.doesNotMatch(grantsgovDetails, /assertScheduledSourceAllowed\(db, ORG_ID, SOURCE, "https:\/\/api\.grants\.gov\/v1\/api\/search2"/);
assert.match(verifier, /select\("source_url,permitted_fields"\)/);
assert.match(verifier, /\.eq\("enabled", true\)/);
assert.match(verifier, /const verificationField = \["title", "notice_title", "notice-title", "tender"\]/);
assert.doesNotMatch(verifier, /\["title", "source_url"\]/);
assert.match(verifier, /assertScheduledSourceAllowed/);
assert.match(verifier, /let sourceRegistryId = ""/);
assert.match(verifier, /sourceRegistryId = await assertScheduledSourceAllowed/);
assert.match(verifier, /registryIdentity\.source_url/);
assert.match(verifier, /sector_source_runs/);
assert.match(verifier, /const concurrency = 1/);
assert.match(verifier, /source_name", String\(row\.source_name/);
assert.match(verifier, /closureSignals = \[/);
assert.match(verifier, /classifySectorOpportunityCurrentStatus/);
assert.match(verifier, /current_status_method/);
assert.match(verifier, /shouldRefreshSectorOpportunityStatus/);
assert.match(verifier, /current_status_evidence/);
assert.match(verifier, /current_status_checked_at/);
assert.match(health, /\.eq\("access_mode", "public_no_key"\)/);
assert.match(health, /\.in\("rights_status", \["open_data", "permission_granted", "licensed"\]\)/);
assert.match(health, /manual_sources_probed: 0/);
assert.doesNotMatch(health, /row\.access_mode === "manual"\)\s*\{\s*method = "HEAD"/);

for (const path of [
  "supabase/functions/velora-scheduled-remote-work-discovery/index.ts",
  "supabase/functions/velora-freelance-opportunity-import/index.ts"
]) {
  const source = read(path);
  assert.match(source, /source_url:"https:\/\/himalayas\.app"/);
  assert.match(source, /submission_url:link/);
  assert.match(source, /application_link_preserved_unchanged:true/);
  assert.match(source, /guid:x\.guid/);
  assert.match(source, /x\.categories/);
  assert.match(source, /v<1000000000000\?v\*1000:v/);
}
for (const path of [
  "supabase/functions/velora-kadppa-open-data-import/index.ts",
  "supabase/functions/velora-scheduled-worldbank-discovery/index.ts",
  "supabase/functions/velora-ted-procurement-import/index.ts",
  "supabase/functions/velora-worldbank-procurement-import/index.ts",
  "supabase/functions/velora-public-feed-import/index.ts",
  "supabase/functions/velora-scheduled-remote-work-discovery/index.ts",
  "supabase/functions/velora-freelance-opportunity-import/index.ts"
]) {
  const source = read(path);
  assert.match(source, /sector_source_runs/, path + " must record rate-limited source-run evidence");
  assert.match(source, /source_registry_id/, path + " must bind run evidence to the reviewed source registry row");
}

for (const path of [
  "supabase/functions/velora-scheduled-grantsgov-discovery/index.ts",
  "supabase/functions/velora-scheduled-ted-discovery/index.ts",
  "supabase/functions/velora-scheduled-ustda-discovery/index.ts",
  "supabase/functions/velora-scheduled-worldbank-discovery/index.ts",
  "supabase/functions/velora-afdb-procurement-import/index.ts"
]) {
  const source = read(path);
  assert.doesNotMatch(source, /p_fetched_count\s*:\s*0/, path + " must not erase fetched counts after a partial failure");
  assert.match(source, /p_candidate_count\s*:\s*candidateCount/, path + " must retain candidate counts after a partial failure");
  assert.match(source, /p_inserted_count\s*:\s*insertedCount/, path + " must retain inserted counts after a partial failure");
  assert.match(source, /finalization_error/, path + " must expose failed source-run finalization");
  assert.match(source, /finalized\s*!==\s*true/, path + " must detect a compare-and-set finalization miss");
}

for (const path of [
  "supabase/functions/velora-scheduled-grantsgov-discovery/index.ts",
  "supabase/functions/velora-scheduled-ted-discovery/index.ts",
  "supabase/functions/velora-scheduled-ustda-discovery/index.ts",
  "supabase/functions/velora-scheduled-worldbank-discovery/index.ts",
  "supabase/functions/velora-afdb-procurement-import/index.ts",
  "supabase/functions/velora-afdb-corporate-solicitations-import/index.ts",
  "supabase/functions/velora-kadppa-open-data-import/index.ts",
  "supabase/functions/velora-freelance-opportunity-import/index.ts",
  "supabase/functions/velora-scheduled-remote-work-discovery/index.ts",
  "supabase/functions/velora-public-feed-import/index.ts",
  "supabase/functions/velora-worldbank-procurement-import/index.ts",
  "supabase/functions/velora-ted-procurement-import/index.ts",
  "supabase/functions/velora-grantsgov-detail-enrichment/index.ts"
]) {
  const source = read(path);
  assert.match(source, /finalization_error/, path + " must surface a failed finalization to the caller");
  assert.match(source, /finalized\s*!==\s*true/, path + " must detect a false compare-and-set result");
}

console.log("PASS: scheduled source-rights preflight contracts (" + importers.length + " importers)");
