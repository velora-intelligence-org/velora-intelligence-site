import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const eligibility = read("../supabase/functions/velora-grantsgov-eligibility-retry/index.ts");
const status = read("../supabase/functions/velora-grantsgov-status-reconciler/index.ts");
const ocds = read("../supabase/functions/_shared/ocds-fetch.ts");
const etenders = read("../supabase/functions/velora-south-africa-etenders-discovery/index.ts");
const preflight = read("../supabase/functions/_shared/source-rights-preflight.ts");

// Provider response bodies must never be copied into thrown errors or persisted output.
for (const [name, source] of [["eligibility", eligibility], ["status", status], ["OCDS", ocds]]) {
  assert.doesNotMatch(source, /response\.text\(\)/, name + " must not read raw response text");
  assert.doesNotMatch(source, /raw\.slice\(/, name + " must not excerpt provider bodies");
}
assert.doesNotMatch(eligibility, /e\.message|text\(e\)/, "eligibility result must not serialize exception messages");
assert.doesNotMatch(status, /e\.message|error\.message/, "status outputs must not serialize exception or database messages");
assert.match(status, /return "upstream_or_processing_error"/, "status errors use bounded categories");
assert.doesNotMatch(etenders, /error\.message|message\.slice\(/, "eTenders must not persist raw exception details");
assert.match(etenders, /error_summary: safeErrorCode/, "eTenders persists only a bounded error code");
assert.doesNotMatch(preflight, /failure\.message|error\.message/, "preflight must not persist database or exception details");
assert.match(preflight, /source_rights_preflight_denied/, "preflight uses a bounded failure summary");
console.log("Restored-worker upstream error redaction contracts passed.");
