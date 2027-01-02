import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../supabase/functions/velora-agent/index.ts", import.meta.url), "utf8");
const page = readFileSync(new URL("../agent.html", import.meta.url), "utf8");

test("agent history stores metadata only, never submitted task or generated output", () => {
  const insert = source.match(/supabase\.from\("agent_runs"\)\.insert\(\{([\s\S]*?)\}\)/);
  assert.ok(insert, "agent_runs insert must remain present");
  assert.match(insert[1], /task:\s*"Private agent run \(content not retained\)"/);
  assert.match(insert[1], /output:\s*null/);
  assert.doesNotMatch(insert[1], /task\s*,|output:\s*result\.output/);
});

test("the agent UI does not query or render private task content from history", () => {
  assert.match(page, /select\('id,status,model,created_at'\)/);
  assert.doesNotMatch(page, /select\('id,task,status,model,created_at'\)/);
  assert.match(page, /Private agent run \(content not retained\)/);
});

test("agent still returns generated output to the authenticated caller", () => {
  assert.match(source, /output:\s*result\.output/);
  assert.match(source, /saved:\s*true/);
});
