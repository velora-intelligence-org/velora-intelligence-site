import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const files = [
  "supabase/functions/velora-scheduled-freetender-discovery/index.ts",
  "supabase/functions/velora-nigeria-open-contracting-discovery/index.ts",
  "supabase/functions/velora-south-africa-etenders-discovery/index.ts",
];
for (const path of files) {
  const source = readFileSync(new URL("../" + path, import.meta.url), "utf8");
  const gate = source.indexOf("assertScheduledSourceAllowed(");
  const publisherRequest = Math.max(source.indexOf("await fetch("), source.indexOf("await fetchPinnedHttps("));
  assert.ok(gate >= 0, path + ": missing shared source-rights reservation");
  assert.ok(publisherRequest > gate, path + ": publisher request must follow source-rights reservation");
  assert.match(source, /source_registry_id\s*:\s*sourceRegistryId/, path + ": source run must retain exact registry identity");
  assert.doesNotMatch(source, /from\(["']sector_source_registry["']\)\s*\.update/, path + ": importer must not self-activate or rewrite registry rights");
}
