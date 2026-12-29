import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync(new URL("../supabase/migrations/20261228020000_opportunity_geography_provenance.sql", import.meta.url), "utf8");

test("geography ISO2 values must exist in the authoritative country catalogue", () => {
  assert.match(migration, /foreign key \(issuer_jurisdiction_iso2\) references public\.velora_country_catalog\(country_code\)/i);
  assert.match(migration, /foreign key \(opportunity_location_iso2\) references public\.velora_country_catalog\(country_code\)/i);
  assert.equal((migration.match(/foreign key \(issuer_jurisdiction_iso2\)/gi) || []).length, 1);
  assert.equal((migration.match(/foreign key \(opportunity_location_iso2\)/gi) || []).length, 1);
});

test("catalogue membership applies to both opportunity tables", () => {
  assert.match(migration, /'public\.opportunities'::regclass/i);
  assert.match(migration, /'public\.sector_opportunities'::regclass/i);
  assert.match(migration, /target_table, constraint_name\)/i);
});

test("raw publisher geography remains separate and is not destructively rewritten", () => {
  assert.match(migration, /source_country_raw text/i);
  assert.match(migration, /source_country_field text/i);
  assert.doesNotMatch(migration, /update\s+(?:public\.)?(?:opportunities|sector_opportunities)\s+set\s+country\s*=/i);
});
