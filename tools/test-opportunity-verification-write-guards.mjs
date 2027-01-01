import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const migration = await readFile("supabase/migrations/20261226200000_protect_opportunity_verification_and_source_rights.sql", "utf8");
const legacyMigration = await readFile("supabase/migrations/20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql", "utf8");
const page = await readFile("discovery-quality-centre.html", "utf8");
const sqlTest = await readFile("supabase/tests/opportunity_verification_write_guards_test.sql", "utf8");
const registryWriterPaths = [
  "supabase/functions/velora-ted-procurement-import/index.ts",
  "supabase/functions/velora-worldbank-procurement-import/index.ts",
  "supabase/functions/velora-public-feed-import/index.ts",
  "supabase/functions/velora-kadppa-open-data-import/index.ts",
  "supabase/functions/velora-freelance-opportunity-import/index.ts",
];
const registryWriters = await Promise.all(registryWriterPaths.map((path) => readFile(path, "utf8")));

test("authenticated opportunity inserts cannot self-attest verification", () => {
  assert.match(migration, /new\.source_verified := false/);
  assert.match(migration, /new\.current_status_verification := 'unverified'/);
  assert.match(migration, /new\.current_status_checked_at := null/);
  assert.match(migration, /new\.eligibility_status := 'unassessed'/);
  assert.match(migration, /new\.eligible_countries := array\[\]::text\[\]/);
  assert.match(migration, /new\.status := 'new'/);
});

test("members cannot directly update opportunity verification fields", () => {
  assert.match(migration, /revoke update on public\.sector_opportunities from public, anon, authenticated/i);
  assert.match(migration, /revoke truncate, references, trigger on public\.sector_opportunities/i);
  assert.match(migration, /revoke truncate, references, trigger on public\.sector_source_registry/i);
  assert.match(migration, /drop policy if exists sector_opportunities_update_member/i);
  assert.match(migration, /velora_guard_sector_opportunity_verification/);
  assert.match(migration, /velora_guard_sector_opportunity_verification\(\)[\s\S]*?security invoker/i);
});

test("owner review RPC requires evidence and cannot change system verification", () => {
  assert.match(migration, /Only the workspace owner may record verified eligibility reviews/);
  assert.match(migration, /p_evidence_url is null or p_evidence_note is null/);
  assert.match(migration, /Eligibility cannot be marked verified before trusted source verification/);
  assert.match(migration, /Qualification requires trusted source verification/);
  assert.match(migration, /current_status_verification is distinct from 'verified_open'/);
  assert.match(migration, /current_status_checked_at is null/);
  assert.match(migration, /source_verified is distinct from true/);
  assert.match(migration, /v_eligibility is distinct from 'eligible_verified'/);
  assert.match(migration, /set eligibility_status = v_eligibility,[\s\S]*?status = v_status/);
  assert.doesNotMatch(migration, /set source_verified\s*=/);
  assert.match(migration, /sector_opportunity_review_events/);
  assert.match(migration, /Opportunity review audit is append-only/);
  assert.match(migration, /trg_sector_opportunity_review_events_no_truncate/);
  assert.doesNotMatch(migration, /grant select, insert on public\.sector_opportunity_review_events to service_role/i);
});

test("member-created source registry entries cannot claim reuse rights", () => {
  assert.match(migration, /new\.rights_status := 'unreviewed'/);
  assert.match(migration, /new\.permitted_fields := array\[\]::text\[\]/);
  assert.match(migration, /new\.health_status := 'not_tested'/);
  assert.match(migration, /new\.enabled := false/);
  assert.match(migration, /new\.access_mode := 'manual'/);
  assert.match(migration, /new\.created_by := auth\.uid\(\)/);
  assert.match(migration, /new\.coverage_scope := 'unspecified'/);
  assert.match(migration, /new\.last_success_at := null/);
  assert.match(migration, /Source identity, access and reuse rights are controlled by trusted administrators/);
});

test("service-role importers cannot change source rights or reactivate disabled sources", () => {
  assert.match(migration, /new\.rights_status := 'unreviewed'/);
  assert.match(migration, /new\.rights_status := old\.rights_status/);
  assert.match(migration, /new\.permitted_fields := old\.permitted_fields/);
  assert.match(migration, /new\.enabled := old\.enabled/);
  assert.match(migration, /workers may update operational health only/);
  assert.match(legacyMigration, /enabled = false/);
  assert.match(legacyMigration, /where enabled is true/);
  assert.match(sqlTest, /service_role importer changed source rights or re-enabled an unapproved source/);
});

test("Discovery Quality Centre uses the owner evidence RPC, not direct flag writes", () => {
  assert.match(page, /db\.rpc\('velora_record_sector_opportunity_review'/);
  assert.doesNotMatch(page, /from\('sector_opportunities'\)\.update/);
  assert.doesNotMatch(page, /source_verified\s*:\s*true/);
  assert.match(page, /System source\/current-status verification flags were not changed/);
});

test("PostgreSQL regression fixture covers forged insert, member denial, trusted writer and owner audit", () => {
  assert.match(sqlTest, /forged INSERT verification fields were not reset/);
  assert.match(sqlTest, /member directly updated source_verified/);
  assert.match(sqlTest, /member changed source rights status/);
  assert.match(sqlTest, /non-owner invoked eligibility review RPC/);
  assert.match(sqlTest, /service_role/);
  assert.match(sqlTest, /owner review audit evidence missing/);
});

test("interactive importers preflight reviewed source rights and never self-register or self-enable sources", () => {
  for (const source of registryWriters) {
    assert.match(source, /SUPABASE_SERVICE_ROLE_KEY/);
    assert.match(source, /registryDb\s*=\s*createClient/);
    assert.match(source, /assertScheduledSourceAllowed/);
    assert.doesNotMatch(source, /\.from\(["']sector_source_registry["']\)\.(?:upsert|update|insert)/);
  }
});

test("legacy verification values are snapshotted and reset without deleting opportunities", () => {
  assert.match(legacyMigration, /sector_opportunity_verification_legacy_snapshot/);
  assert.match(legacyMigration, /on conflict \(opportunity_id\) do nothing/i);
  assert.match(legacyMigration, /set source_verified = false/);
  assert.match(legacyMigration, /current_status_verification = 'unverified'/);
  assert.match(legacyMigration, /eligibility_status = 'unassessed'/);
  assert.match(legacyMigration, /eligible_countries = array\[\]::text\[\]/);
  assert.match(legacyMigration, /workflow_status text not null/);
  assert.match(legacyMigration, /workflow_status, snapshot_reason/);
  assert.match(legacyMigration, /status = case when status = 'qualified' then 'screening' else status end/);
  assert.match(sqlTest, /workflow_status='qualified'/);
  assert.match(sqlTest, /status='screening'/);
  assert.match(sqlTest, /workspace owner modified immutable snapshot/);
  assert.match(sqlTest, /ordinary member read owner-only legacy snapshot/);
  assert.match(legacyMigration, /Legacy verification snapshot is append-only/);
  assert.match(legacyMigration, /on delete restrict/i);
  assert.match(migration, /on delete restrict/i);
  assert.doesNotMatch(legacyMigration, /delete from public\.sector_opportunities/i);
  assert.match(legacyMigration, /sector_source_registry_legacy_snapshot/);
  assert.match(legacyMigration, /rights_status = case/);
  assert.match(legacyMigration, /health_status = 'not_tested'/);
  assert.match(sqlTest, /Enabled-only legacy source/);
  assert.match(sqlTest, /enabled-only legacy source was not disabled by reset/);
  assert.match(migration, /velora_guard_sector_source_registry_rights\(\)[\s\S]*?security invoker/i);
});
