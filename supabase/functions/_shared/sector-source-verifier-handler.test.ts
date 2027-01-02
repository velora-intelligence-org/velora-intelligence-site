import { assertEquals, assertStringIncludes } from "jsr:@std/assert@1";
import { inspect } from "../velora-sector-opportunity-source-verifier/index.ts";

const row = {
  id: "opportunity-test",
  title: "Senior Product Analyst Position",
  source_name: "Jobicy",
  source_url: "https://jobicy.com/jobs/senior-product-analyst",
  source_verified: false,
  match_explanation: {},
  deadline_at: "2027-02-01T00:00:00.000Z",
  published_at: "2027-01-01T00:00:00.000Z",
  current_status_verification: "unverified",
  current_status_checked_at: null,
};

class Query {
  operation = "select";
  payload: any;
  constructor(private db: FakeDb, private table: string) {}
  select(_columns?: string) { return this; }
  eq(_key: string, _value: unknown) { return this; }
  is(_key: string, _value: unknown) { return this; }
  update(payload: any) { this.operation = "update"; this.payload = payload; return this; }
  insert(payload: any) { this.operation = "insert"; this.payload = payload; return this; }
  maybeSingle() { return Promise.resolve(this.db.resolve(this, "maybeSingle")); }
  single() { return Promise.resolve(this.db.resolve(this, "single")); }
}

class FakeDb {
  reserveDenied = false;
  heartbeatOwned = true;
  casMatches = true;
  updates: any[] = [];
  sourceRunInserts = 0;
  finalizations: any[] = [];
  rpcCalls: string[] = [];
  from(table: string) { return new Query(this, table); }
  async rpc(name: string, args: any) {
    this.rpcCalls.push(name);
    if (name === "velora_reserve_source_ingestion") {
      return this.reserveDenied
        ? { data: null, error: { message: "publisher rights not granted" } }
        : { data: "registry-test", error: null };
    }
    if (name === "velora_heartbeat_source_run") return { data: this.heartbeatOwned, error: null };
    if (name === "velora_finalize_source_run") {
      this.finalizations.push(args);
      return { data: true, error: null };
    }
    throw new Error("Unexpected RPC: " + name);
  }
  resolve(query: Query, terminal: string): any {
    if (query.table === "sector_source_registry") {
      return { data: { source_url: "https://jobicy.com/api/jobs", permitted_fields: ["title"] }, error: null };
    }
    if (query.table === "sector_source_runs" && query.operation === "insert") {
      this.sourceRunInserts++;
      return { data: { id: "source-run-test" }, error: null };
    }
    if (query.table === "sector_opportunities" && query.operation === "update") {
      this.updates.push(query.payload);
      return { data: this.casMatches ? { id: row.id } : null, error: null };
    }
    throw new Error("Unexpected query: " + query.table + "/" + query.operation + "/" + terminal);
  }
}

async function withPublisherPage<T>(fn: (fetcher: typeof fetch) => Promise<T>): Promise<{ result: T; calls: number }> {
  let calls = 0;
  const fetcher = (async () => {
    calls++;
    return new Response(
      "<html><title>Senior Product Analyst Position</title><body>Applications are open. Apply now.</body></html>",
      { status: 200, headers: { "content-type": "text/html; charset=utf-8" } },
    );
  }) as typeof fetch;
  return { result: await fn(fetcher), calls };
}

Deno.test("source-rights denial prevents publisher fetch and source-run creation", async () => {
  const db = new FakeDb();
  db.reserveDenied = true;
  const { result, calls } = await withPublisherPage((fetcher) => inspect({ ...row, db }, fetcher));
  assertEquals(result.outcome, "source_rights_preflight_denied");
  assertEquals(result.source_verified, false);
  assertEquals(db.rpcCalls.includes("velora_heartbeat_source_run"), false);
  assertEquals(db.updates.length, 0);
  assertEquals(db.sourceRunInserts, 0);
  assertEquals(calls, 0);
});

Deno.test("lost source-run lease prevents the opportunity compare-and-set write", async () => {
  const db = new FakeDb();
  db.heartbeatOwned = false;
  const { result } = await withPublisherPage((fetcher) => inspect({ ...row, db }, fetcher));
  assertEquals(result.outcome, "source_run_lease_lost");
  assertEquals(db.updates.length, 0);
  assertEquals(db.finalizations.length, 0);
});

Deno.test("stale compare-and-set is reported as concurrent change and finalizes partial", async () => {
  const db = new FakeDb();
  db.casMatches = false;
  const { result } = await withPublisherPage((fetcher) => inspect({ ...row, db }, fetcher));
  assertEquals(result.outcome, "concurrent_verification_changed");
  assertEquals(result.source_verified, false);
  assertEquals(db.finalizations.length, 1);
  assertEquals(db.finalizations[0].p_status, "partial");
});

Deno.test("generic publisher reachability writes source provenance but never a verified-open status", async () => {
  const db = new FakeDb();
  const { result } = await withPublisherPage((fetcher) => inspect({ ...row, db }, fetcher));
  assertEquals(result.outcome, "reachable_title_match");
  assertEquals(result.source_verified, true);
  assertEquals(result.current_status_verification, "unverified");
  assertEquals(db.updates.length, 1);
  assertEquals(db.updates[0].current_status_verification, "unverified");
  assertEquals(db.finalizations.length, 1);
  assertEquals(db.finalizations[0].p_status, "succeeded");
  assertStringIncludes(String(db.updates[0].match_explanation.source_page_verification.detail), "reachable");
  assertEquals(db.updates[0].match_explanation.source_page_verification.current_status_evidence.classification, "unverified");
});

Deno.test("generic page verification preserves source-specific current-status provenance", async () => {
  const db = new FakeDb();
  const sourceSpecificEvidence = {
    method: "official_canadabuys_csv_reference_and_title_match",
    outcome: "verified_open",
    reference_match: true,
    title_match: true,
  };
  const sourceSpecificRow = {
    ...row,
    source_name: "CanadaBuys — Open Tender Notices CSV",
    source_url: "https://canadabuys.canada.ca/en/tender-opportunities",
    source_verified: true,
    current_status_verification: "verified_open",
    current_status_checked_at: "2027-01-02T10:00:00.000Z",
    match_explanation: { source_verification: sourceSpecificEvidence },
    db,
  };
  const { result } = await withPublisherPage((fetcher) => inspect(sourceSpecificRow, fetcher));
  assertEquals(result.source_verified, true);
  assertEquals(result.current_status_verification, "verified_open");
  assertEquals(db.updates.length, 1);
  assertEquals(db.updates[0].current_status_verification, undefined);
  assertEquals(db.updates[0].current_status_checked_at, undefined);
  assertEquals(
    db.updates[0].match_explanation.source_verification,
    sourceSpecificEvidence,
  );
  assertEquals(
    db.updates[0].match_explanation.source_page_verification.current_status_evidence.classification,
    "unverified",
  );
});
