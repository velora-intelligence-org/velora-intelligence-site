import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../supabase/functions/velora-scheduled-worldbank-discovery/index.ts", import.meta.url), "utf8");

test("World Bank importer checks source rights before its single publisher request", () => {
  const gate = source.indexOf("assertScheduledSourceAllowed(db,ORG_ID,SOURCE,SOURCE_URL");
  const request = source.indexOf("await fetch(API_BASE+");
  assert.ok(gate >= 0 && request > gate, "rights reservation must precede the publisher request");
  assert.equal((source.match(/await fetch\(API_BASE\+/g) || []).length, 1,
    "the importer must make one page request rather than a separate count probe");
  assert.doesNotMatch(source, /probeResponse|probeRaw|count request/);
});

test("World Bank dataset count comes from the fetched page response and may be unknown", () => {
  assert.match(source, /let datasetCount: number \| null = null/);
  assert.match(source, /const totalValue=Number\(payload\.total\)/);
  assert.match(source, /datasetCount=Number\.isFinite\(totalValue\)&&totalValue>=0\?totalValue:null/);
  assert.match(source, /p_result_summary:[\s\S]*dataset_count:datasetCount/);
});
