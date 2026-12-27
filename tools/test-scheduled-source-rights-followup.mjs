import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const cases = [
  ["FreeTender", "supabase/functions/velora-scheduled-freetender-discovery/index.ts", "await fetch(SOURCE_URL"],
  ["Nigeria Open Contracting", "supabase/functions/velora-nigeria-open-contracting-discovery/index.ts", "await fetch("],
  ["South Africa eTenders", "supabase/functions/velora-south-africa-etenders-discovery/index.ts", "await fetch(url"],
  ["CanadaBuys CSV", "supabase/functions/velora-canadabuys-csv-connector/index.ts", "res=await fetch(CSV_URL"],
  ["Opportunity source verifier", "supabase/functions/velora-sector-opportunity-source-verifier/index.ts", "await fetch(url.toString()"]
];
for (const [name, path, fetchMarker] of cases) {
  const source = read(path);
  const gate = name.startsWith("CanadaBuys") ? source.indexOf("await assertCanadaBuysAllowed") :
    name === "Opportunity source verifier" ? source.indexOf("assertOpportunityOriginAllowed(row.db") :
    name === "Nigeria Open Contracting" ? source.indexOf("assertScheduledSourceAllowed(db, ORG, s.name") :
    name === "South Africa eTenders" ? source.indexOf("assertScheduledSourceAllowed(db, ORG_ID, SOURCE, SOURCE_URL") :
    source.indexOf("assertScheduledSourceAllowed(db, ORG_ID, SOURCE, SOURCE_URL");
  const request = source.indexOf(fetchMarker);
  assert.ok(gate >= 0 && request >= 0 && gate < request, name + " must check current permission before first publisher request");
  assert.doesNotMatch(source, /from\(["']sector_source_registry["']\)\.(?:upsert|update|insert)/, name + " must not rewrite rights, enablement, or source health");
}
const canada = read("supabase/functions/velora-canadabuys-csv-connector/index.ts");
assert.match(canada, /assertCanadaBuysAllowed/);
assert.doesNotMatch(canada, /from\(["']velora_global_source_intake["']\)\.update/, "CanadaBuys importer must not mutate its own authorization record");
const helper = read("supabase/functions/_shared/source-rights-preflight.ts");
assert.match(helper, /rights_status/);
assert.match(helper, /automation_allowed/);
assert.match(helper, /auth_required/);
assert.match(helper, /permitted_actions/);
assert.match(helper, /velora_assert_source_ingestion_allowed/);
assert.match(helper, /assertOpportunityOriginAllowed/);
console.log("PASS: five scheduled paths are gated before publisher requests and cannot self-enable sources");
