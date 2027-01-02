import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync("supabase/migrations/20270102030000_guard_client_provider_attestation.sql", "utf8");
const fixture = readFileSync("tools/test-provider-attestation-guard.sql", "utf8");

test("provider attestation role is isolated, NOLOGIN and not assumed by API roles", () => {
  assert.match(migration, /CREATE ROLE velora_provider_attestor NOLOGIN NOINHERIT NOSUPERUSER/);
  assert.match(migration, /ALTER ROLE velora_provider_attestor[\s\S]*?NOLOGIN NOINHERIT NOSUPERUSER/);
  assert.match(migration, /REVOKE velora_provider_attestor FROM anon, authenticated, service_role/);
  assert.match(migration, /GRANT UPDATE\(adapter_verified,adapter_verified_at,adapter_verification_evidence\)[\s\S]*?ON public\.job_applications TO velora_provider_attestor/);
  assert.match(migration, /ON public\.velora_submission_cases TO velora_provider_attestor/);
  assert.doesNotMatch(migration, /GRANT velora_provider_attestor TO (service_role|authenticated|anon)/);
});

test("only the dedicated provider attestor may set or rewrite adapter verification", () => {
  assert.match(migration, /current_user='velora_provider_attestor'/);
  assert.match(migration, /Only the dedicated provider-attestor principal may create adapter verification evidence/);
  assert.match(migration, /Only the dedicated provider-attestor principal may set or change adapter verification evidence/);
  assert.match(migration, /v_new - v_adapter_columns/);
  assert.match(migration, /The provider attestor cannot change applicant content, ownership, workspace, route or other application fields/);
  assert.match(migration, /CREATE TRIGGER guard_submission_case_provider_attestation_fields/);
});

test("API users can revoke stale evidence but cannot forge positive attestation", () => {
  assert.match(migration, /v_new_verified AND NOT v_old_verified/);
  assert.match(migration, /v_new_verified_at IS NOT NULL AND v_new_verified_at IS DISTINCT FROM v_old_verified_at/);
  assert.match(migration, /v_new_evidence <> '\{\}'::jsonb AND v_new_evidence IS DISTINCT FROM v_old_evidence/);
  assert.match(fixture, /Authenticated client self-attested an adapter/);
  assert.match(fixture, /Authenticated client inserted provider adapter attestation/);
  assert.match(fixture, /Generic service_role self-attested an adapter/);
  assert.match(fixture, /Authenticated client self-attested a submission-case adapter/);
  assert.match(fixture, /Generic service_role self-attested a submission case/);
  assert.match(fixture, /Safe user-side adapter attestation revocation did not succeed/);
});

test("normal application content remains editable and provider attestor cannot insert applications", () => {
  assert.match(fixture, /Ordinary user edit remains permitted/);
  assert.match(fixture, /Ordinary unverified application/);
  assert.match(fixture, /Provider attestor must not be able to create application or submission-case rows/);
  assert.match(fixture, /Provider attestor changed applicant content/);
  assert.match(fixture, /Provider attestor changed submission case content/);
});
