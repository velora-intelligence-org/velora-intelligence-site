import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync("supabase/functions/velora-grantsgov-readonly-status-verifier/index.ts", "utf8");

test("Grants.gov endpoint checks the exact registry permission before any publisher request", () => {
  assert.match(source, /sector_source_registry/);
  assert.match(source, /permission\?\.enabled !== true/);
  assert.match(source, /permission\?\.rights_status !== "open_data"/);
  assert.match(source, /permission\?\.health_status !== "healthy"/);
  assert.match(source, /permission\?\.access_mode !== "public_no_key"/);
  assert.match(source, /requiredFields\.some\(field => !permittedFields\.includes\(field\)\)/);
  assert.ok(source.indexOf("sector_source_registry") < source.indexOf("const verification = await verifyOneGrantsGovSourceRecord"));
});

test("Grants.gov endpoint is bounded and read-only", () => {
  assert.match(source, /MAX_RECORDS = 3/);
  assert.match(source, /mode: "read_only_no_persistence"/);
  assert.doesNotMatch(source, /\.insert\s*\(|\.update\s*\(|\.upsert\s*\(|\.rpc\s*\(/);
  assert.match(source, /databaseWrites: false/);
  assert.match(source, /submissionActions: false/);
});
