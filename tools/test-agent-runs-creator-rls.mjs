import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync(new URL("../supabase/migrations/20270102090000_agent_runs_creator_rls.sql", import.meta.url), "utf8");
const setup = readFileSync(new URL("../backend/supabase/agent-system.sql", import.meta.url), "utf8");

test("migration is safe when optional agent_runs setup has not been installed", () => {
  assert.match(migration, /to_regclass\('public\.agent_runs'\) is not null/i);
});

test("run history SELECT requires both creator ownership and organization membership", () => {
  for (const source of [migration, setup]) {
    assert.match(source, /for select\s+to authenticated\s+using\s*\([\s\S]*?user_id\s*=\s*\(select auth\.uid\(\)\)[\s\S]*?private\.is_org_member\(organization_id\)/i);
    assert.doesNotMatch(source, /for select\s+to authenticated\s+using\s*\(\s*private\.is_org_member\(organization_id\)\s*\)/i);
  }
});

test("run inserts remain self-owned and membership-bound", () => {
  for (const source of [migration, setup]) {
    assert.match(source, /for insert\s+to authenticated\s+with check\s*\([\s\S]*?user_id\s*=\s*\(select auth\.uid\(\)\)[\s\S]*?private\.is_org_member\(organization_id\)/i);
  }
});

test("the migration does not disable RLS or broaden privileges", () => {
  assert.match(migration, /enable row level security/i);
  assert.doesNotMatch(migration, /disable row level security|grant\s+all/i);
});
