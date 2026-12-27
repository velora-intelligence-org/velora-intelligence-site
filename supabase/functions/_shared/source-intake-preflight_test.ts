import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { assertGlobalSourceIntakeAllowed } from "./source-intake-preflight.ts";

function mockDb(data: unknown, error: unknown = null) {
  const calls: unknown[][] = [];
  const builder = {
    select(value: string) { calls.push(["select", value]); return this; },
    eq(column: string, value: unknown) { calls.push(["eq", column, value]); return this; },
    contains(column: string, value: unknown) { calls.push(["contains", column, value]); return this; },
    maybeSingle() { return Promise.resolve({ data, error }); }
  };
  return {
    calls,
    db: {
      from(table: string) { calls.push(["from", table]); return builder; }
    }
  };
}

const identity = {
  organizationId: "fe577b61-ce5a-4a47-9663-32cf9a19b2d7",
  sourceId: "74766e20-30b4-48e5-9360-f59a970c10c3",
  sourceName: "CanadaBuys — Open Tender Notices CSV",
  sourceUrl: "https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv"
};

Deno.test("source-intake gate requires exact identity, connected state, permitted rights and ingestion actions", async () => {
  const { db, calls } = mockDb({ id: identity.sourceId });
  const result = await assertGlobalSourceIntakeAllowed(
    db, identity.organizationId, identity.sourceId, identity.sourceName, identity.sourceUrl,
    ["ingest", "read_public_records"]
  );
  assertEquals(result, identity.sourceId);
  assertEquals(calls.some(x => x[0] === "eq" && x[1] === "rights_status" && x[2] === "permitted"), true);
  assertEquals(calls.some(x => x[0] === "eq" && x[1] === "automation_allowed" && x[2] === true), true);
  assertEquals(calls.some(x => x[0] === "eq" && x[1] === "auth_required" && x[2] === false), true);
  assertEquals(calls.some(x => x[0] === "eq" && x[1] === "status" && x[2] === "connected"), true);
  assertEquals(calls.some(x => x[0] === "eq" && x[1] === "connector_state" && x[2] === "connected"), true);
  assertEquals(calls.some(x => x[0] === "contains" && x[1] === "permitted_actions" &&
    JSON.stringify(x[2]) === JSON.stringify(["ingest", "read_public_records"])), true);
});

Deno.test("source-intake gate fails closed when the exact authorized row is absent", async () => {
  const { db } = mockDb(null);
  await assertRejects(
    () => assertGlobalSourceIntakeAllowed(
      db, identity.organizationId, identity.sourceId, identity.sourceName, identity.sourceUrl,
      ["ingest", "read_public_records"]
    ),
    Error,
    "absent, disabled, unpermitted"
  );
});

Deno.test("source-intake gate rejects an empty action scope before querying", async () => {
  const { db, calls } = mockDb({ id: identity.sourceId });
  await assertRejects(
    () => assertGlobalSourceIntakeAllowed(
      db, identity.organizationId, identity.sourceId, identity.sourceName, identity.sourceUrl, []
    ),
    Error,
    "explicit permitted actions"
  );
  assertEquals(calls.length, 0);
});
