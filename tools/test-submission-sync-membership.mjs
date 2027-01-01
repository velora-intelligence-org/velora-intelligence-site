import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync("supabase/migrations/20261229180000_enforce_membership_in_submission_sync.sql", "utf8");
const casesFn = migration.slice(migration.indexOf("function public.velora_sync_submission_cases()"), migration.indexOf("function public.velora_sync_submission_case_documents()"));
const docsFn = migration.slice(migration.indexOf("function public.velora_sync_submission_case_documents()"));

test("submission sync derives actor from auth.uid and pins SECURITY DEFINER search_path", () => {
  assert.match(casesFn, /v_user uuid:=auth\.uid\(\)/);
  assert.match(casesFn, /security definer set search_path=''/);
  assert.match(docsFn, /v_user uuid:=auth\.uid\(\)/);
  assert.match(docsFn, /security definer set search_path=''/);
});

test("all five source tables require current organization membership before case upsert", () => {
  for (const alias of ["a", "f", "c", "s"]) {
    assert.ok(casesFn.includes("om.organization_id=" + alias + ".organization_id and om.user_id=v_user"), "missing source membership predicate for " + alias);
  }
  assert.equal((casesFn.match(/om.organization_id=s.organization_id and om.user_id=v_user/g) || []).length, 2, "freelance and supplier sources must both be scoped");
  assert.equal((casesFn.match(/do update set[\s\S]*?where velora_submission_cases\.created_by=v_user and exists\(select 1 from public\.organization_members/g) || []).length, 5, "every conflict update must recheck creator ownership and membership");
});

test("document linking requires current membership and matching source/case workspace", () => {
  assert.match(docsFn, /a\.organization_id=c\.organization_id and exists\(select 1 from public\.organization_members om where om\.organization_id=c\.organization_id and om\.user_id=v_user\)/);
  assert.match(docsFn, /f\.organization_id=c\.organization_id and exists\(select 1 from public\.organization_members om where om\.organization_id=c\.organization_id and om\.user_id=v_user\)/);
});

test("public sync RPC execute grants remain authenticated-only", () => {
  assert.equal((migration.match(/revoke all on function public\.velora_sync_submission_/g) || []).length, 2);
  assert.equal((migration.match(/grant execute on function public\.velora_sync_submission_/g) || []).length, 2);
  assert.doesNotMatch(migration, /grant execute on function public\.velora_sync_submission_[^;]+ to (?:public|anon)/);
});


test("all five conflict updates preserve the existing case creator boundary", () => {
  assert.equal(casesFn.split("where velora_submission_cases.created_by=v_user and exists(select 1 from public.organization_members").length - 1, 5);
});

test("both sync RPCs explicitly revoke service_role execution", () => {
  assert.ok(migration.includes("revoke all on function public.velora_sync_submission_cases() from public,anon,service_role;"));
  assert.ok(migration.includes("revoke all on function public.velora_sync_submission_case_documents() from public,anon,service_role;"));
});
