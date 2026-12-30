import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read=(p)=>readFileSync(new URL(p,import.meta.url),"utf8");
const connector=read("../supabase/functions/velora-canadabuys-csv-connector/index.ts");
const utils=read("../supabase/functions/velora-canadabuys-csv-connector/csv-utils.ts");
const reconcile=read("../supabase/functions/velora-canadabuys-official-reconcile/index.ts");
const config=read("../supabase/config.toml");
const migration=read("../supabase/migrations/20261229170000_canadabuys_single_fetch_rights_gate.sql");

assert.match(connector,/REQUIRED_ACTIONS=.*verify_current_status/);
assert.doesNotMatch(connector,/created_by:\s*["'][0-9a-f-]{36}["']/i,
  "source-imported opportunities must not be attributed to a human account");
assert.match(connector,/organization_id:ORG_ID,created_by:null/,
  "source-imported opportunities use the nullable system-owned creator representation");
assert.match(connector,/REQUIRED_FIELDS=.*reference_number.*solicitation_number.*tender_status.*procurement_category/);
assert.match(connector,/rights_status/);
assert.match(connector,/automation_allowed/);
assert.match(connector,/permitted_actions/);
assert.match(connector,/permitted_fields/);
assert.match(connector,/refresh_interval_minutes/);
assert.match(connector,/next_check_at/);
assert.match(connector,/connector_state:"running"/,
  "an atomic source reservation must enter the explicit running state");
assert.match(connector,/leaseExpiresAt/);
assert.match(connector,/velora_finalize_canadabuys_csv_run/,
  "registry success, run audit and terminal intake state must be committed through one transactional RPC");
assert.doesNotMatch(connector,/\.from\("sector_source_registry"\)\s*\.update\(/,
  "success finalization must not update the source registry outside the atomic RPC");
assert.match(connector,/finalNextCheckAt=finalized\.next_check_at/,
  "successful connector response must use the exact schedule returned by atomic finalization");
assert.match(connector,/next_check_at:finalNextCheckAt/);
assert.doesNotMatch(connector,/next_check_at:claim\.nextCheckAt/,
  "connector response must not read the unassigned nextCheckAt property");
assert.match(connector,/async function renewClaim/);
assert.match(connector,/\.eq\("connector_state","running"\)\.eq\("next_check_at",claim\.leaseExpiresAt\)/,
  "success and failure finalization must be conditional on retaining the same lease");
assert.match(utils,/input\.connectorState==="running"/);
assert.match(utils,/nextCheck<=input\.nowMs/,
  "an expired running lease must be reclaimable even after last_checked_at was advanced");

assert.match(connector,/assertSourceRightsAndClaim\(db\)/);
assert.ok(connector.indexOf("assertSourceRightsAndClaim(db)")<connector.indexOf("const dataset=await fetchDataset()"),
  "rights and refresh preflight must run before the official CSV fetch");
assert.equal((connector.match(/await fetch\(/g)||[]).length,1,
  "daily CanadaBuys adapter must perform exactly one external fetch");
assert.match(connector,/external_fetch_count:1/);
assert.match(connector,/last_checked_at:null,next_check_at:retryAt/,
  "a failed daily run must clear the attempt timestamp and schedule a bounded retry");
assert.match(connector,/retryAfterMinutes=Math\.min\(1440,15\*2\*\*Math\.min\(failureCount-1,7\)\)/,
  "failure retries must use bounded exponential backoff capped at 24 hours");
assert.match(connector,/retry_after_minutes:retryAfterMinutes/,
  "the retry delay must be recorded in the source-run audit metadata");
assert.match(connector,/hostname\.toLowerCase\(\)!=="canadabuys\.canada\.ca"/,
  "notice URLs must remain on the official CanadaBuys host");
assert.match(connector,/velora_reconcile_canadabuys_records/);
assert.match(connector,/reconcileExistingRecords/);
assert.match(connector,/inconclusive_records:reconciliation\.inconclusive/);
assert.match(utils,/inconclusive\+\+/,
  "ambiguous status or close-date evidence must remain inconclusive");
assert.match(connector,/body\.commit!==true/);
assert.match(connector,/external_fetch_performed:false/);
assert.doesNotMatch(connector,/record\.description/,
  "free-text tender descriptions must not be ingested");
assert.match(connector,/Official CanadaBuys tender notice\. Review the linked original notice/);
assert.doesNotMatch(utils,/description:/,
  "CSV parser must not retain free-text tender descriptions");

assert.doesNotMatch(reconcile,/\bfetch\s*\(/,
  "separate reconcile endpoint must not download the CSV again");
assert.match(reconcile,/blocked_single_fetch_policy/);
assert.match(reconcile,/external_fetch_performed:false/);

assert.match(connector,/withSupabase\(\{auth:"secret:velora_scheduler"\}/,
  "the JWT-disabled endpoint must independently require the named scheduler secret");
assert.match(config,/\[functions\.velora-canadabuys-csv-connector\]\s*verify_jwt = false/);
assert.match(config,/\[functions\.velora-canadabuys-official-reconcile\]\s*verify_jwt = false/);
assert.match(migration,/verify_current_status/);
assert.match(migration,/reference_number/);
assert.match(migration,/solicitation_number/);
assert.match(migration,/tender_status/);
assert.match(migration,/refresh_interval_minutes = 1440/);
assert.doesNotMatch(migration,/cron\.schedule|cron\.job/,
  "source-rights migration must not enable or modify schedules");
assert.doesNotMatch(connector,/74766e20-30b4-48e5-9360-f59a970c10c3/,
  "connector must resolve source identity by workspace registry, not a hard-coded row id");
assert.doesNotMatch(reconcile,/74766e20-30b4-48e5-9360-f59a970c10c3/);
assert.doesNotMatch(migration,/74766e20-30b4-48e5-9360-f59a970c10c3|75a7b4ff-53bd-4820-972e-5887099f6e3b/,
  "forward migration must resolve source rows by stable registry identity");

console.log("PASS: CanadaBuys rights preflight, one-fetch policy, privacy and schedule boundaries");
