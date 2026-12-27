import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const helper = read("supabase/functions/_shared/source-rights-preflight.ts");
const migration = read("supabase/migrations/20261226230000_enforce_scheduled_source_rights_preflight.sql");
const reset = read("supabase/migrations/20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql");
const health = read("supabase/functions/velora-source-registry-health-check/index.ts");
const sqlTest = read("supabase/tests/opportunity_verification_write_guards_test.sql");
const canadaBuys = read("supabase/functions/velora-canadabuys-official-reconcile/index.ts");
const verifier = read("supabase/functions/velora-sector-opportunity-source-verifier/index.ts");
const scheduler = read("backend/supabase/activate-scheduler.sql");
const mapping = read("docs/VELORA_FOLLOWUP_SOURCE_PATH_MAPPING.md");

const importers = [
  ["Grants.gov discovery", "supabase/functions/velora-scheduled-grantsgov-discovery/index.ts", "const pages = []"],
  ["TED discovery", "supabase/functions/velora-scheduled-ted-discovery/index.ts", "const response = await fetch(API"],
  ["USTDA discovery", "supabase/functions/velora-scheduled-ustda-discovery/index.ts", "const response=await fetch(FEED_URL"],
  ["AfDB project procurement", "supabase/functions/velora-afdb-procurement-import/index.ts", "const response=await fetch(FEED_URL"],
  ["AfDB corporate solicitations", "supabase/functions/velora-afdb-corporate-solicitations-import/index.ts", "const response=await fetch(FEED_URL"],
  ["Grants.gov detail enrichment", "supabase/functions/velora-grantsgov-detail-enrichment/index.ts", "const { data: pending, error: pendingError }"]
];

assert.match(helper, /velora_assert_source_ingestion_allowed/);
assert.match(helper, /p_organization_id/);
assert.match(helper, /p_source_name/);
assert.match(helper, /p_source_url/);
assert.match(helper, /p_required_fields/);
assert.match(migration, /security definer/i);
assert.match(migration, /coalesce\(auth\.role\(\), ''\) <> 'service_role'/);
assert.match(migration, /s\.enabled is true/);
assert.match(migration, /s\.rights_status in \('open_data', 'permission_granted', 'licensed'\)/);
assert.match(migration, /s\.access_mode = 'public_no_key'/);
assert.match(migration, /s\.health_status = 'healthy'/);
assert.match(migration, /s\.permitted_fields @> p_required_fields/);
assert.match(reset, /set enabled = false,/);
assert.match(sqlTest, /FAIL: missing source row passed preflight/);
assert.match(sqlTest, /FAIL: disabled source passed preflight/);
assert.match(sqlTest, /FAIL: manual-only source passed preflight/);
assert.match(sqlTest, /FAIL: empty-scope source passed preflight/);
assert.match(sqlTest, /FAIL: authenticated user executed service-only source preflight/);

for (const [name, path, beforeMarker] of importers) {
  const source = read(path);
  assert.match(source, /assertScheduledSourceAllowed/ , name + " must import the shared preflight");
  const gate = source.indexOf("assertScheduledSourceAllowed(db");
  const marker = source.indexOf(beforeMarker);
  assert.ok(gate >= 0 && marker >= 0 && gate < marker, name + " must gate before publisher fetch or downstream opportunity query");
  assert.doesNotMatch(source, /from\(["']sector_source_registry["']\)\.(?:upsert|update|insert)/,
    name + " must not self-create, self-enable, or self-mark source health");
}

assert.match(health, /\.eq\("access_mode", "public_no_key"\)/);
assert.match(health, /\.in\("rights_status", \["open_data", "permission_granted", "licensed"\]\)/);
assert.match(health, /manual_sources_probed: 0/);
assert.doesNotMatch(health, /row\.access_mode === "manual"\)\s*\{\s*method = "HEAD"/);


assert.match(canadaBuys, /from\\("global_discovery_sources"\\)/);
assert.match(canadaBuys, /source_code",SOURCE_INTAKE_CODE/);
assert.match(canadaBuys, /integration_status","connected"/);
assert.match(canadaBuys, /is_enabled",true/);
assert.match(canadaBuys, /assertScheduledSourceAllowed\\(db,ORG_ID,SOURCE_NAME,CSV_URL/);
const intakeGate = canadaBuys.indexOf("const intakeAuthorizationId=await assertCanadaBuysSourceIntakeAllowed(db)");
const canadaRightsGate = canadaBuys.indexOf("const registryId=await assertScheduledSourceAllowed(db,ORG_ID,SOURCE_NAME,CSV_URL");
const canadaFetch = canadaBuys.indexOf("const dataset=await fetchDataset()");
assert.ok(intakeGate >= 0 && canadaRightsGate > intakeGate && canadaFetch > canadaRightsGate,
  "CanadaBuys must pass separate source-intake authorization and exact registry rights before downloading the CSV");

assert.match(verifier, /assertScheduledSourceAllowed/);
assert.match(verifier, /source_rights_preflight_denied/);
assert.match(verifier, /source_registry_id: sourceRegistryId/);\nassert.match(verifier, /\\.select\\("source_url"\\)/);\nassert.match(verifier, /registryRows\\.length !== 1/);\nassert.match(verifier, /sourceRegistryUrl,/);
const verifierGate = verifier.indexOf("sourceRegistryId = await assertScheduledSourceAllowed");
const verifierFetch = verifier.indexOf("const response = await fetch(url.toString()");
assert.ok(verifierGate >= 0 && verifierFetch > verifierGate,
  "Opportunity verifier must pass exact source rights before each publisher request");
assert.match(mapping, /FreeTender[\\s\\S]*no repository-declared cron job or cron URL/i);
assert.match(mapping, /Nigeria Open Contracting[\\s\\S]*user-authenticated POST endpoint/i);
assert.match(mapping, /South Africa eTenders[\\s\\S]*No South Africa eTenders-specific Edge Function or repository-declared cron URL/i);
assert.doesNotMatch(scheduler, /FreeTender|Nigeria Open Contracting|South Africa eTenders/i);

console.log("PASS: scheduled source-rights preflight contracts (" + importers.length + " importers + CanadaBuys + verifier)");
