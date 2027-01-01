import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync(new URL("../supabase/migrations/20261223170000_seed_global_sector_country_coverage.sql", import.meta.url), "utf8");

test("seeds every active country-sector pair without claiming coverage", () => {
  assert.match(migration, /cross join public\.velora_country_catalog/i);
  assert.match(migration, /where c\.active = true/i);
  assert.match(migration, /'not_assessed'/i);
  assert.match(migration, /on conflict \(organization_id, sector_key, country_code\) do nothing/i);
});

test("counts only declared source scope and real opportunity rows", () => {
  assert.match(migration, /from public\.sector_source_registry source/i);
  assert.match(migration, /source\.country_codes/i);
  assert.match(migration, /from public\.sector_opportunities opportunity/i);
  assert.match(migration, /opportunity\.country_code = coverage\.country_code/i);
  assert.match(migration, /verified_source_count = 0/i);
});

test("does not promote an unassessed pair to verified", () => {
  assert.doesNotMatch(migration, /coverage_status\s*=\s*'verified'/i);
  assert.match(migration, /access-rights review and verification remain required/i);
});
