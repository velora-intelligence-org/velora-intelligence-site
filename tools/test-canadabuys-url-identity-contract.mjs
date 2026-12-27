import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  AUTHORIZED_CANADABUYS_FIELDS,
  parseAuthorizedCanadaBuysCsv,
  normalizeCanadaBuysNoticeUrl,
  reconcileByAuthorizedNoticeUrl,
} from "../supabase/functions/velora-canadabuys-official-reconcile/authorized-records.mjs";

const fixture = JSON.parse(readFileSync(new URL("./fixtures/sector-opportunities-production-catalog-contract.json", import.meta.url), "utf8"));
assert.equal(fixture.table, "sector_opportunities");
assert.equal(fixture.columns.length, 52);
assert.deepEqual(fixture.unique_key, ["organization_id", "duplicate_key"]);
assert.equal(fixture.rls.enabled, true);
assert.equal(fixture.acl.authenticated_table_update, true);
assert.ok(fixture.rls.policies.some((policy) => policy.command === "UPDATE"),
  "The captured live catalog must preserve the observed UPDATE policy until its guard migration is deployed.");
assert.deepEqual(AUTHORIZED_CANADABUYS_FIELDS, ["notice_title", "buyer", "publication_date", "closing_date", "notice_url"]);

const csv = [
  "notice_title,buyer,publication_date,closing_date,notice_url",
  '"Bridge rehabilitation, phase 2","Public Works","2026-12-01","2027-01-31","https://canadabuys.canada.ca/en/tender-opportunities/123"',
].join("\n");
const parsed = parseAuthorizedCanadaBuysCsv(csv);
assert.equal(parsed.records.length, 1);
assert.equal(parsed.records[0].notice_title, "Bridge rehabilitation, phase 2");
assert.equal(parsed.records[0].closing_date, "2027-01-31",
  "Date-only closing dates must be preserved, not assigned an invented timezone.");
assert.equal(parsed.records[0].notice_url, "https://canadabuys.canada.ca/en/tender-opportunities/123");

const existing = [
  { id: "match", source_record_id: parsed.records[0].notice_url, source_url: parsed.records[0].notice_url, title: "Bridge rehabilitation, phase 2" },
  { id: "wrong-source", source_record_id: "https://example.org/tender/123", source_url: "https://example.org/tender/123", title: "Bridge rehabilitation, phase 2" },
];
const reconciled = reconcileByAuthorizedNoticeUrl(existing, parsed.records);
assert.equal(reconciled.matches.length, 1);
assert.equal(reconciled.matches[0].opportunity_id, "match");
assert.equal(reconciled.titleMismatches, 0);
assert.equal(reconciled.unmatched, 1);
assert.equal(reconciled.matches[0].closing_date, "2027-01-31");
const titleMismatch = reconcileByAuthorizedNoticeUrl([
  { id: "wrong-title", source_record_id: parsed.records[0].notice_url, source_url: parsed.records[0].notice_url, title: "Different tender" },
], parsed.records);
assert.equal(titleMismatch.matches.length, 0);
assert.equal(titleMismatch.titleMismatches, 1);
const duplicateExisting = reconcileByAuthorizedNoticeUrl([
  { id: "duplicate-a", source_record_id: parsed.records[0].notice_url, source_url: parsed.records[0].notice_url, title: parsed.records[0].notice_title },
  { id: "duplicate-b", source_record_id: parsed.records[0].notice_url, source_url: parsed.records[0].notice_url, title: parsed.records[0].notice_title },
], parsed.records);
assert.equal(duplicateExisting.matches.length, 0, "Duplicate existing identities must never select an arbitrary row.");
assert.equal(duplicateExisting.ambiguous, 2);
assert.equal("is_open" in reconciled.matches[0], false);
assert.equal("current_status_verification" in reconciled.matches[0], false);

assert.throws(() => normalizeCanadaBuysNoticeUrl("http://canadabuys.canada.ca/tender/1"), /authorized/);
assert.throws(() => normalizeCanadaBuysNoticeUrl("https://example.org/tender/1"), /authorized/);
assert.throws(() => normalizeCanadaBuysNoticeUrl("https://canadabuys.canada.ca/tender/1#fragment"), /authorized/);
assert.throws(() => parseAuthorizedCanadaBuysCsv(csv.replace("notice_url", "url")), /missing/);
assert.throws(() => parseAuthorizedCanadaBuysCsv(csv + "\nDuplicate,Buyer,2026-12-02,2027-02-01,https://canadabuys.canada.ca/en/tender-opportunities/123"), /Duplicate/);
assert.throws(() => parseAuthorizedCanadaBuysCsv(csv.replace("2027-01-31", "31/01/2027")), /ISO date/);
assert.throws(() => parseAuthorizedCanadaBuysCsv(csv.replace("2027-01-31", "2027-02-30")), /invalid calendar date/);
assert.throws(() => parseAuthorizedCanadaBuysCsv(csv.replace("2027-01-31", "2027-01-31T25:00:00Z")), /invalid time/);
assert.doesNotThrow(() => parseAuthorizedCanadaBuysCsv(csv.replace("2027-01-31", "2028-02-29")));

console.log("PASS: CanadaBuys authorized five-field CSV and URL-identity contract; catalog fixture contains 52 production columns.");

const endpoint = readFileSync(new URL("../supabase/functions/velora-canadabuys-official-reconcile/index.ts", import.meta.url), "utf8");
const scopeGate = endpoint.indexOf('outcome:"adapter_scope_incompatible"');
const datasetFetch = endpoint.indexOf("const dataset=await fetchDataset()");
const legacyRpcCall = endpoint.indexOf('db.rpc("velora_reconcile_canadabuys_records"');
assert.ok(scopeGate >= 0, "The production endpoint must retain its explicit incompatible-scope response.");
assert.ok(datasetFetch > scopeGate, "The source-rights scope gate must execute before any CSV fetch.");
assert.ok(legacyRpcCall > scopeGate, "The legacy verification RPC must remain unreachable behind the fail-closed gate.");
assert.match(endpoint.slice(scopeGate, datasetFetch), /No CSV request or reconciliation was performed/);
