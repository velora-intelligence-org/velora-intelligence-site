import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const source = readFileSync(
  new URL("../supabase/functions/velora-grantsgov-detail-enrichment/index.ts", import.meta.url),
  "utf8",
);

test("Grants.gov detail enrichment uses the fixed-endpoint pinned HTTPS POST transport", () => {
  assert.match(source, /import \{ fetchPinnedHttpsPostJson \} from "\.\.\/\.\.\/\.\.\/functions\/\.\.\/\_shared\/pinned-https-transport\.ts"/);
  assert.match(source, /fetchPinnedHttpsPostJson\(\s*DETAIL_API,\s*JSON\.stringify\(\{ opportunityId: Number\(id\) \}\)/);
  assert.doesNotMatch(source, /response = await fetch\(DETAIL_API/);
  assert.match(source, /AbortSignal\.timeout\(10_000\)/);
});
