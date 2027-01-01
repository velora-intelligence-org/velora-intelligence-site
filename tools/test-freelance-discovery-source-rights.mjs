import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../supabase/functions/freelance-discovery/index.ts", import.meta.url), "utf8");

test("freelance discovery requires the exact Velora workspace membership", () => {
  assert.match(source, /from\("organization_members"\)/);
  assert.match(source, /VELORA INTELLIGENCE workspace membership required/);
  assert.doesNotMatch(source, /memberships\[0\]/);
});

test("freelance discovery queries the current source registry before publisher requests", () => {
  assert.match(source, /from\("sector_source_registry"\)/);
  assert.match(source, /\.eq\("enabled", true\)/);
  assert.match(source, /\.eq\("rights_status", "open_data"\)/);
  assert.match(source, /\.eq\("health_status", "healthy"\)/);
  assert.match(source, /selectApprovedRemoteFeeds\(registry \|\| \[\]\)/);
  const gate = source.indexOf("const approved = selectApprovedRemoteFeeds");
  const firstPublisherCall = source.indexOf('fetchFeed("Jobicy"');
  assert.ok(gate >= 0 && firstPublisherCall > gate, "publisher requests must follow the exact registry allowlist");
});

test("only exact approved Jobicy and Himalayas feeds can be fetched", () => {
  assert.match(source, /fetchFeed\("Jobicy", row\.source_url/);
  assert.match(source, /fetchFeed\("Himalayas", row\.source_url/);
  assert.doesNotMatch(source, /fetchFeed\("Remote OK"/);
  assert.doesNotMatch(source, /fetchFeed\("Arbeitnow"/);
  assert.doesNotMatch(source, /fetchWeWorkRemotely\(/);
  assert.match(source, /Remote OK, Arbeitnow and We Work Remotely are excluded/);
});
