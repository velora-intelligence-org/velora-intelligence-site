import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../supabase/functions/velora-grantsgov-detail-enrichment/index.ts", import.meta.url), "utf8");

assert.match(source, /type DetailFailureCode/);
for (const code of ["invalid_id", "timeout", "network_error", "http_error", "invalid_json", "invalid_payload", "unknown_error"]) {
  assert.ok(source.includes('"' + code + '"'), "Missing safe diagnostic code: " + code);
}
assert.match(source, /response\.json\(\)/);
assert.match(source, /typeof payload\.data !== "object" \|\| Array\.isArray\(payload\.data\)/);
assert.match(source, /new DetailFetchError\("http_error", response\.status\)/);
assert.match(source, /errorSamples\.push\(message\)/);
assert.match(source, /error_summary: message\.slice\(0, 1000\)/);
assert.doesNotMatch(source, /response\.text\(\)/);
assert.doesNotMatch(source, /raw\.slice/);
assert.doesNotMatch(source, /e\.message/);
assert.doesNotMatch(source, /txt\(e\)/);
assert.doesNotMatch(source, /source_record_id.*message/);
assert.match(source, /GRANTSGOV_DETAIL_ATTEMPTED_ERROR: " \+ message/);
console.log("Grants.gov detail error redaction contract passed.");
