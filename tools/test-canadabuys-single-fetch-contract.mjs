import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");
const connector = read("supabase/functions/velora-canadabuys-csv-connector/index.ts");
const utils = read("supabase/functions/velora-canadabuys-csv-connector/csv-utils.ts");
const legacy = read("supabase/functions/velora-canadabuys-official-reconcile/index.ts");
const leaseMigration = read("supabase/migrations/20261230010000_canadabuys_claim_lease_recovery.sql");
const finalizationMigration = read("supabase/migrations/20261230220000_canadabuys_atomic_finalization.sql");
const config = read("supabase/config.toml");

test("CanadaBuys connector performs one bounded official fetch only after both rights gates and lease claim", () => {
  const fetchDataset = connector.slice(connector.indexOf("async function fetchDataset"), connector.indexOf("export default"));
  assert.match(connector, /import \\{ fetchPinnedHttps \\} from "\.\\.\\/_shared\\/pinned-https-transport\\.ts"/);
  assert.equal((fetchDataset.match(/fetchPinnedHttps\\(/g) || []).length, 1);
  assert.doesNotMatch(fetchDataset, /\\bfetch\\s*\\(/);
  assert.match(connector, /MAX_BYTES=1_000_000/);
  assert.ok(connector.indexOf("assertSourceRightsAndClaim(db)") < connector.indexOf("externalFetchPerformed=true"));
  assert.ok(connector.indexOf("externalFetchPerformed=true") < connector.indexOf("const dataset=await fetchDataset()"));
  assert.ok(connector.indexOf("revalidateClaimRights(db,claim)") < connector.indexOf("externalFetchPerformed=true"));
  assert.match(connector, /evaluateCanadaBuysSourceRights\(intake,registry,CSV_URL\)/);
  assert.match(connector, /redirect:"manual"/);
  assert.match(connector, /20_000/);
  assert.match(connector, /MAX_BYTES=10_000_000/);
  assert.match(connector, /if\(body\.commit!==true\)/);
  assert.match(connector, /external_fetch_performed:\s*false/);
});

test("CanadaBuys preflight requires the full action and field scope plus daily refresh", () => {
  assert.match(utils, /"verify_current_status"/);
  assert.match(utils, /"reference_number"/);
  assert.match(utils, /"solicitation_number"/);
  assert.match(utils, /"tender_status"/);
  assert.match(utils, /"procurement_category"/);
  assert.match(utils, /CANADABUYS_MIN_REFRESH_MINUTES = 1440/);
  assert.match(utils, /rights_status === "permitted"/);
  assert.match(utils, /rights_status === "open_data"/);
  assert.match(utils, /health_status === "healthy"/);
  assert.match(utils, /licenceHost === "open.canada.ca"/);
  assert.match(utils, /rate_limit_policy[\s\S]*24 hours/);
});

test("legacy reconciliation endpoint is a no-fetch blocked stub", () => {
  assert.doesNotMatch(legacy, /\bfetch\s*\(/);
  assert.match(legacy, /blocked_legacy_endpoint/);
  assert.match(legacy, /external_fetch_performed:\s*false/);
});

test("forward lease and finalization migrations do not expand source rights", () => {
  assert.match(leaseMigration, /connector_state = ANY/);
  assert.match(leaseMigration, /'running'/);
  assert.match(finalizationMigration, /velora_finalize_canadabuys_csv_run/);
  for (const migration of [leaseMigration, finalizationMigration]) {
    assert.doesNotMatch(migration, /SET\s+permitted_fields\s*=/i);
    assert.doesNotMatch(migration, /SET\s+permitted_actions\s*=/i);
    assert.doesNotMatch(migration, /SET\s+rights_status\s*=/i);
  }
  assert.equal(existsSync(new URL("../supabase/migrations/20261229170000_canadabuys_single_fetch_rights_gate.sql", import.meta.url)), false);
});

test("both scheduler-authenticated CanadaBuys functions have explicit Supabase config", () => {
  assert.match(config, /\[functions\.velora-canadabuys-official-reconcile\][\s\S]*?verify_jwt = false/);
  assert.match(config, /\[functions\.velora-canadabuys-csv-connector\][\s\S]*?verify_jwt = false/);
});
