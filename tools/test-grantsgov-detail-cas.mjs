import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const source = readFileSync(new URL("../supabase/functions/velora-grantsgov-detail-enrichment/index.ts", import.meta.url), "utf8");

test("Grants.gov detail enrichment confirms the guarded update actually changed one row", () => {
  const updateAt = source.indexOf(".update(update)");
  const selectAt = source.indexOf('.select("id")', updateAt);
  const maybeSingleAt = source.indexOf(".maybeSingle()", selectAt);
  const noRowAt = source.indexOf('if (!updatedOpportunity) throw new DetailFetchError("concurrent_verification_changed")', maybeSingleAt);
  const enrichedAt = source.indexOf("enriched++;", noRowAt);
  assert.ok(updateAt >= 0 && selectAt > updateAt, "guarded update must return its affected row");
  assert.ok(maybeSingleAt > selectAt, "the result must be singular");
  assert.ok(noRowAt > maybeSingleAt, "a zero-row CAS must be treated as a concurrent change");
  assert.ok(enrichedAt > noRowAt, "enriched count must only increment after confirmed update");
  assert.match(source, /"concurrent_verification_changed"/);
});

test("detail updates remain restricted to unverified opportunities", () => {
  const updateAt = source.indexOf(".update(update)");
  const updateEnd = source.indexOf(".maybeSingle()", updateAt);
  const guardedUpdate = source.slice(updateAt, updateEnd);
  assert.match(guardedUpdate, /\.eq\("id", row\.id\)/);
  assert.match(guardedUpdate, /\.eq\("source_verified", false\)/);
});
