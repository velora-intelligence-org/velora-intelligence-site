/**
 * Static migration-contract checks only.
 *
 * These tests inspect the exact checked-in SQL text. They do NOT execute SQL,
 * connect to Supabase/Postgres, reproduce the full production schema, test RLS
 * at runtime, or validate recovered-framework input/mapping interfaces.
 * Unknown columns and recovered-package inputs are deliberately out of scope.
 *
 * Run from the repository root:
 *   node --test tools/test-recovered-framework-migration-contracts.mjs
 */
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = (path) => readFileSync(path, "utf8");

const applicationLink = migration(
  "supabase/migrations/20261218061000_link_applications_to_sector_opportunities.sql",
);
const submissionCases = migration(
  "supabase/migrations/20261221005900_unified_submission_case_execution.sql",
);
const trustGuards = migration(
  "supabase/migrations/20261226200000_protect_opportunity_verification_and_source_rights.sql",
);

test("application linkage references the canonical sector opportunity table", () => {
  assert.match(
    applicationLink,
    /alter table public\.job_applications\s+add column if not exists source_opportunity_id uuid\s+references public\.sector_opportunities\(id\) on delete set null/i,
  );
  assert.match(
    applicationLink,
    /create index if not exists job_applications_source_opportunity_idx\s+on public\.job_applications\(source_opportunity_id\)/i,
  );
});

test("application linkage is unique per organisation and opportunity", () => {
  assert.match(
    applicationLink,
    /create unique index if not exists job_applications_org_source_opportunity_unique\s+on public\.job_applications\(organization_id, source_opportunity_id\)\s+where source_opportunity_id is not null/i,
  );
});

test("application URL backfill is constrained to the same organisation", () => {
  assert.match(
    applicationLink,
    /where s\.organization_id = a\.organization_id\s+and a\.source_url is not null\s+and s\.source_url = a\.source_url/i,
  );
});

test("submission cases declare the five supported application categories", () => {
  assert.match(
    submissionCases,
    /application_type text not null check\s*\(application_type in \('job','grant','tender','freelance','supplier'\)\)/i,
  );
});

test("submission cases enforce the declared lifecycle and idempotency key", () => {
  assert.match(
    submissionCases,
    /status text not null default 'draft' check\s*\(status in \('draft','ready_for_review','queued','claimed','filled_waiting_review','human_checkpoint','submission_unknown','receipt_detected','submitted','withdrawn'\)\)/i,
  );
  assert.match(
    submissionCases,
    /unique\(organization_id,application_type,source_table,source_record_id\)/i,
  );
});

test("verified submission route constraint accepts only HTTPS", () => {
  assert.match(
    submissionCases,
    /constraint velora_submission_cases_https_route check\s*\(verified_submission_url is null or verified_submission_url ~\* '\^https:\/\/'\)/i,
  );
});

test("submission case RLS policies bind access to creator and organisation membership", () => {
  assert.match(
    submissionCases,
    /create policy velora_submission_cases_select_own[\s\S]*?using\s*\(created_by=auth\.uid\(\) and exists\(select 1 from public\.organization_members/i,
  );
  assert.match(
    submissionCases,
    /create policy velora_submission_cases_insert_own[\s\S]*?with check\s*\(created_by=auth\.uid\(\) and exists\(select 1 from public\.organization_members/i,
  );
  assert.match(
    submissionCases,
    /create policy velora_submission_cases_update_own[\s\S]*?using\s*\(created_by=auth\.uid\(\)[\s\S]*?with check\s*\(created_by=auth\.uid\(\)/i,
  );
});

test("member-created opportunity rows cannot self-attest trusted verification", () => {
  assert.match(trustGuards, /new\.source_verified := false/i);
  assert.match(trustGuards, /new\.current_status_verification := 'unverified'/i);
  assert.match(trustGuards, /new\.current_status_checked_at := null/i);
  assert.match(trustGuards, /new\.eligibility_status := 'unassessed'/i);
  assert.match(trustGuards, /new\.eligible_countries := array\[\]::text\[\]/i);
  assert.match(trustGuards, /new\.status := 'new'/i);
});

test("ordinary authenticated users cannot rewrite opportunity verification fields", () => {
  assert.match(
    trustGuards,
    /new\.source_verified is distinct from old\.source_verified[\s\S]*?new\.current_status_verification is distinct from old\.current_status_verification[\s\S]*?new\.current_status_checked_at is distinct from old\.current_status_checked_at[\s\S]*?new\.eligibility_status is distinct from old\.eligibility_status[\s\S]*?new\.eligible_countries is distinct from old\.eligible_countries/i,
  );
  assert.match(
    trustGuards,
    /revoke update on public\.sector_opportunities from public, anon, authenticated/i,
  );
});

test("member-created source registry rows receive unreviewed, disabled defaults", () => {
  assert.match(trustGuards, /new\.rights_status := 'unreviewed'/i);
  assert.match(trustGuards, /new\.permitted_fields := array\[\]::text\[\]/i);
  assert.match(trustGuards, /new\.access_mode := 'manual'/i);
  assert.match(trustGuards, /new\.enabled := false/i);
  assert.match(trustGuards, /new\.health_status := 'not_tested'/i);
});

test("owner review cannot qualify an opportunity without independent verification and eligibility", () => {
  assert.match(
    trustGuards,
    /v_eligibility = 'eligible_verified' and v_row\.source_verified is distinct from true/i,
  );
  assert.match(
    trustGuards,
    /v_status = 'qualified' and \([\s\S]*?v_row\.source_verified is distinct from true[\s\S]*?v_row\.current_status_verification is distinct from 'verified_open'[\s\S]*?v_row\.current_status_checked_at is null[\s\S]*?v_eligibility is distinct from 'eligible_verified'[\s\S]*?v_row\.deadline_at is null/i,
  );
});

test("uncertain submission outcomes are explicitly protected from blind retries", () => {
  assert.match(
    submissionCases,
    /'submission_unknown'[\s\S]*?Uncertain submission outcome; automatic retry blocked\./i,
  );
  assert.match(
    submissionCases,
    /coalesce\(j\.output->>'execution_state',''\) not in \('submitting','submission_unknown'\)/i,
  );
});

test("receipt reporting requires a reference or HTTPS confirmation URL", () => {
  assert.match(
    submissionCases,
    /p_outcome='receipt_detected'[\s\S]*?confirmation_reference[\s\S]*?confirmation_url[\s\S]*?\^https:\/\//i,
  );
});
