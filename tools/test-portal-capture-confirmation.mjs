import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

test("portal capture and confirmation hardening is source-controlled", async () => {
  const migration = await readFile("supabase/migrations/20270101023000_portal_capture_confirmation_hardening.sql", "utf8");
  const functionSource = await readFile("supabase/functions/velora-capture-portal-questions/index.ts", "utf8");
  const ui = await readFile("application-command-centre.html", "utf8");
  const packageSource = await readFile("supabase/functions/velora-browser-application-package/index.ts", "utf8");
  const sqlTest = await readFile("supabase/tests/portal_capture_confirmation_hardening_test.sql", "utf8");

  assert.match(migration, /capture_idempotency_key/);
  assert.match(migration, /confirmed_by/);
  assert.match(migration, /confirmed_answer_hash/);
  assert.match(migration, /velora_capture_portal_questions/);
  assert.match(migration, /velora_confirm_portal_answer/);
  assert.match(migration, /Only the handoff initiator may confirm answers/);
  assert.match(functionSource, /p_idempotency_key/);
  assert.match(functionSource, /p_payload_hash/);
  assert.match(ui, /idempotency_key:portalCaptureIdempotencyKey/);
  assert.match(ui, /velora_confirm_portal_answer/);
  assert.match(packageSource, /confirmed_answer_hash/);
  assert.match(packageSource, /confirmed_by/);
  assert.match(packageSource, /sha256Text/);
  assert.match(sqlTest, /identical replay did not return the original saved batch/);
  assert.match(sqlTest, /non-initiator confirmed a portal answer/);
  assert.match(sqlTest, /direct table update forged answer confirmation/);
});

test("portal question options are validated before bounded persistence", async () => {
  const migration = await readFile("supabase/migrations/20270101023000_portal_capture_confirmation_hardening.sql", "utf8");
  const sqlTest = await readFile("supabase/tests/portal_capture_confirmation_hardening_test.sql", "utf8");
  assert.match(migration, /jsonb_typeof\(coalesce\(v_item->'options','\[\]'::jsonb\)\) is distinct from 'array'/);
  assert.match(migration, /jsonb_array_length\(coalesce\(v_item->'options','\[\]'::jsonb\)\) > 30/);
  assert.doesNotMatch(migration, /with ordinality as options\(value, ordinality\)\s+limit 30/);
  assert.match(sqlTest, /portal capture accepted more than 30 options/);
  assert.match(sqlTest, /portal capture accepted a non-array options value/);
});
