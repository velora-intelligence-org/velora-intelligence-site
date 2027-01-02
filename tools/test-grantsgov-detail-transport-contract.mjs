import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const source = readFileSync(
  new URL("../supabase/functions/velora-grantsgov-detail-enrichment/index.ts", import.meta.url),
  "utf8",
);

test("Grants.gov detail enrichment uses the fixed-endpoint pinned HTTPS POST transport", () => {
  assert.ok(source.includes('import { fetchPinnedHttpsPostJson } from "../_shared/pinned-https-transport.ts";'));
  assert.ok(source.includes("fetchPinnedHttpsPostJson(\n      DETAIL_API,\n      JSON.stringify({ opportunityId: Number(id) }),"));
  assert.ok(!source.includes("response = await fetch(DETAIL_API"));
  assert.ok(source.includes("AbortSignal.timeout(10_000)"));
});
