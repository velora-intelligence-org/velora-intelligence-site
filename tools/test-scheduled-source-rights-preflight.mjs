import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const helper = read("supabase/functions/_shared/source-rights-preflight.ts");
const migration = read("supabase/migrations/20261226230000_enforce_scheduled_source_rights_preflight.sql");
const reset = read("supabase/migrations/20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql");
const health = read("supabase/functions/velora-source-registry-health-check/index.ts");
const sqlTest = read("supabase/tests/opportunity_verification_write_guards_test.sql");
const canadaBuys = read("supabase/functions/velora-canadabuys-official-reconcile/index.ts");
const canadaBuysCsv = read("supabase/functions/velora-canadabuys-csv-connector/index.ts");
const sourceIntakeHelper = read("supabase/functions/_shared/source-intake-preflight.ts");
const canadaBuysRightsTest = read("supabase/functions/_shared/canadabuys-source-rights-preflight_test.ts");
const canadaBuysFixture = JSON.parse(read("tools/fixtures/canadabuys-production-source-registry-row.json"));
const freeTender = read("supabase/functions/velora-scheduled-freetender-discovery/index.ts");
const nigeria = read("supabase/functions/velora-nigeria-open-contracting-discovery/index.ts");
const southAfrica = read("supabase/functions/velora-south-africa-etenders-discovery/index.ts");
const globalConnector = read("supabase/functions/velora-global-source-connector-engine/index.ts");
const verifier = read("supabase/functions/velora-sector-opportunity-source-verifier/index.ts");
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


assert.match(sourceIntakeHelper, /from\("velora_global_source_intake"\)/);
assert.match(sourceIntakeHelper, /\.eq\("rights_status", "permitted"\)/);
assert.match(sourceIntakeHelper, /\.eq\("automation_allowed", true\)/);
assert.match(sourceIntakeHelper, /\.eq\("status", "connected"\)/);
assert.match(sourceIntakeHelper, /\.eq\("connector_state", "connected"\)/);
assert.match(sourceIntakeHelper, /\.contains\("permitted_actions", requiredActions\)/);

assert.match(canadaBuys, /assertGlobalSourceIntakeAllowed/);
assert.match(canadaBuys, /assertScheduledSourceAllowed/);
assert.match(canadaBuys, /REGISTRY_SOURCE_NAME="CanadaBuys federal tender opportunities"/);
assert.match(canadaBuys, /REGISTRY_PERMITTED_FIELDS=\["notice_title","buyer","publication_date","closing_date","notice_url"\]/);
assert.match(canadaBuys, /assertGlobalSourceIntakeAllowed\(db,ORG_ID,SOURCE_ID,INTAKE_SOURCE_NAME,CSV_URL/);
assert.match(canadaBuys, /assertScheduledSourceAllowed\(db,ORG_ID,REGISTRY_SOURCE_NAME,CSV_URL,REGISTRY_PERMITTED_FIELDS\)/);
assert.match(canadaBuys, /outcome:"adapter_scope_incompatible"/);
const reconcileIntakeGate = canadaBuys.indexOf("assertGlobalSourceIntakeAllowed(db,ORG_ID,SOURCE_ID,INTAKE_SOURCE_NAME,CSV_URL");
const reconcileRightsGate = canadaBuys.indexOf("assertScheduledSourceAllowed(db,ORG_ID,REGISTRY_SOURCE_NAME,CSV_URL");
const reconcileScopeGuard = canadaBuys.indexOf('outcome:"adapter_scope_incompatible"');
const reconcileFetch = canadaBuys.indexOf("const dataset=await fetchDataset()");
assert.ok(reconcileIntakeGate >= 0 && reconcileRightsGate > reconcileIntakeGate &&
  reconcileScopeGuard > reconcileRightsGate && reconcileFetch > reconcileScopeGuard,
  "CanadaBuys reconciliation must pass both authorizations, then fail closed on the incompatible parser scope before CSV download");
assert.match(canadaBuys, /adapter_scope_incompatible[\\s\\S]*?},409\\)/);
assert.match(canadaBuys, /No CSV request or reconciliation was performed/);
assert.ok(canadaBuys.indexOf("adapter_scope_incompatible") < canadaBuys.indexOf("const dataset=await fetchDataset()"),
  "CanadaBuys reconciliation must stop before fetch while its parser requests unauthorized fields");
assert.doesNotMatch(canadaBuys, /from\(["']sector_source_registry["']\)\.(?:upsert|update|insert)/);

assert.match(canadaBuysRightsTest, /CanadaBuys federal tender opportunities/);
assert.deepEqual(canadaBuysFixture.permitted_fields, ["notice_title", "buyer", "publication_date", "closing_date", "notice_url"]);
assert.equal(canadaBuysFixture.rights_status, "open_data");
assert.match(canadaBuysCsv, /assertGlobalSourceIntakeAllowed/);
assert.match(canadaBuysCsv, /assertScheduledSourceAllowed/);
const csvIntakeGate = canadaBuysCsv.indexOf("assertGlobalSourceIntakeAllowed(db,ORG_ID,SOURCE_ID,INTAKE_SOURCE_NAME,CSV_URL");
const csvRightsGate = canadaBuysCsv.indexOf("assertScheduledSourceAllowed(db,ORG_ID,REGISTRY_SOURCE_NAME,CSV_URL,REGISTRY_PERMITTED_FIELDS");
const csvFetch = canadaBuysCsv.indexOf("res=await fetch(CSV_URL");
assert.ok(csvIntakeGate >= 0 && csvRightsGate > csvIntakeGate && csvFetch > csvRightsGate,
  "Scheduled CanadaBuys CSV connector must pass both intake and registry authorization before fetch");
assert.doesNotMatch(canadaBuysCsv, /from\(["']sector_source_registry["']\)\.(?:upsert|update|insert)/);
assert.match(canadaBuysCsv, /REGISTRY_SOURCE_NAME="CanadaBuys federal tender opportunities"/);
assert.match(canadaBuysCsv, /source_record_id:x.url/);
assert.match(canadaBuysCsv, /created_by:null/);
assert.doesNotMatch(canadaBuysCsv, /created_by:"[0-9a-f-]{36}"/,
  "Scheduled CanadaBuys opportunities must not be attributed to a hard-coded user identity");
assert.match(canadaBuysCsv, /const futureDeadline=records.filter/);
assert.match(canadaBuysCsv, /future_deadline_records:futureDeadline.length/);
assert.doesNotMatch(canadaBuysCsv, /ix\.status|status.?open/);
assert.doesNotMatch(canadaBuysCsv, /open_rows:/);
assert.doesNotMatch(canadaBuysCsv, /reference.?number|ix\.status|ix\.category|ix\.desc/);
assert.doesNotMatch(canadaBuysCsv, /status:"connected"|connector_state:"connected"|adapter_config:\{format:/,
  "CanadaBuys importer must not self-activate or rewrite adapter configuration");

const scheduledImporters = [
  ["FreeTender", freeTender, "assertScheduledSourceAllowed(db,ORG_ID,SOURCE,SOURCE_URL", "await fetch(SOURCE_URL"],
  ["Nigeria Open Contracting", nigeria, "assertScheduledSourceAllowed(db,ORG,s.name,s.url", "await fetch(u"],
  ["South Africa eTenders", southAfrica, "assertScheduledSourceAllowed(db, ORG_ID, SOURCE, SOURCE_URL", "await fetch(url"]
];
for (const [name, source, gateText, fetchText] of scheduledImporters) {
  const gate = source.indexOf(gateText);
  const request = source.indexOf(fetchText);
  assert.ok(gate >= 0 && request > gate, name + " must check the exact source registry row before publisher requests");
  assert.doesNotMatch(source, /from\(["']sector_source_registry["']\)\.(?:upsert|update|insert)/,
    name + " must not create, enable, disable, or mutate source-registry trust/health state");
}
assert.match(nigeria, /source_registry_id:registryId/);
assert.match(southAfrica, /source_registry_id: registryId/);
assert.match(freeTender, /source_registry_id:registryId/);

assert.match(verifier, /assertScheduledSourceAllowed/);
assert.match(verifier, /source_rights_preflight_denied/);
assert.match(verifier, /source_registry_id: sourceRegistryId/);
assert.match(verifier, /\.select\("source_url"\)/);
assert.match(verifier, /registryRows\.length !== 1/);
assert.match(verifier, /sourceRegistryUrl,/);
assert.match(verifier, /south africa national treasury etenders.*etenders\.gov\.za/);
const verifierGate = verifier.indexOf("sourceRegistryId = await assertScheduledSourceAllowed");
const verifierFetch = verifier.indexOf("const response = await fetch(url.toString()");
assert.ok(verifierGate >= 0 && verifierFetch > verifierGate,
  "Opportunity verifier must resolve exactly one canonical registry URL and pass rights before each publisher request");

assert.match(mapping, /velora-canadabuys-csv-import-daily[\s\S]*velora-canadabuys-csv-connector/);
assert.match(mapping, /velora-freetender-discovery-30m[\s\S]*velora-scheduled-freetender-discovery/);
assert.match(mapping, /velora-nigeria-open-contracting-30m[\s\S]*velora-nigeria-open-contracting-discovery/);
assert.match(mapping, /velora-south-africa-etenders-daily[\s\S]*velora-south-africa-etenders-discovery/);
assert.match(mapping, /velora-sector-opportunity-source-verifier-15m[\s\S]*velora-sector-opportunity-source-verifier/);
assert.match(mapping, /velora-global-source-connector-engine-15m/);
assert.match(globalConnector, /assertScheduledSourceAllowed/);
assert.match(globalConnector, /permitted_actions\?\.includes\("ingest"\)/);
assert.match(globalConnector, /permitted_actions\?\.includes\("read_public_records"\)/);
const genericGate = globalConnector.indexOf("assertScheduledSourceAllowed(db,ORG_ID,row.source_name");
const genericFetch = globalConnector.indexOf("fetchPublic(row.source_url");
assert.ok(genericGate >= 0 && genericFetch > genericGate,
  "Generic scheduled source connector must pass exact registry rights before publisher requests");
assert.doesNotMatch(globalConnector, /update\.status="connected"|connector_state:outcome\.outcome/,
  "Generic connector must not self-activate source-intake status or connector state");


console.log("PASS: source-rights preflight contracts (" + importers.length + " existing importers + five named paths + generic engine)");
