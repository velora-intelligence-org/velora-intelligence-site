import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(
  new URL("../supabase/functions/velora-grantsgov-detail-enrichment/index.ts", import.meta.url),
  "utf8",
);

assert.match(source, /Array\.isArray\(payload\.data\)/);
assert.match(source, /invalid_payload/);
assert.doesNotMatch(source, /raw\.slice\(/);
assert.doesNotMatch(source, /errorText\(e\)/);
assert.match(source, /safeErrorSummary\(e\)/);
assert.match(source, /errorSamples\.push\(message\)/);
assert.doesNotMatch(source, /errorSamples\.push\(txt\(row\.source_record_id\)/);

console.log("PASS: Grants.gov detail failures reject arrays and expose only redacted summaries");
