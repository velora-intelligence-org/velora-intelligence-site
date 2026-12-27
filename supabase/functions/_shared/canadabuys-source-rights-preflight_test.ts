import { assertEquals } from "jsr:@std/assert@1";
import { assertScheduledSourceAllowed } from "./source-rights-preflight.ts";

const productionRegistryRow = {
  id: "75a7b4ff-53bd-4820-972e-5887099f6e3b",
  organization_id: "fe577b61-ce5a-4a47-9663-32cf9a19b2d7",
  source_name: "CanadaBuys federal tender opportunities",
  source_url: "https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv",
  permitted_fields: ["notice_title", "buyer", "publication_date", "closing_date", "notice_url"],
};

function exactProductionRowRpc() {
  let calls = 0;
  return {
    get calls() { return calls; },
    rpc(name: string, args: Record<string, unknown>) {
      calls++;
      const exact = name === "velora_assert_source_ingestion_allowed" &&
        args.p_organization_id === productionRegistryRow.organization_id &&
        args.p_source_name === productionRegistryRow.source_name &&
        args.p_source_url === productionRegistryRow.source_url &&
        JSON.stringify(args.p_required_fields) === JSON.stringify(productionRegistryRow.permitted_fields);
      return Promise.resolve({ data: exact ? productionRegistryRow.id : null, error: null });
    },
  };
}

Deno.test("CanadaBuys preflight sends exact production identity and the five permitted fields", async () => {
  const db = exactProductionRowRpc();
  const result = await assertScheduledSourceAllowed(
    db,
    productionRegistryRow.organization_id,
    productionRegistryRow.source_name,
    productionRegistryRow.source_url,
    productionRegistryRow.permitted_fields,
  );
  assertEquals(result, productionRegistryRow.id);
  assertEquals(db.calls, 1);
});

Deno.test("CanadaBuys preflight fails closed when source identity or field scope differs", async () => {
  const db = exactProductionRowRpc();
  let message = "";
  try {
    await assertScheduledSourceAllowed(
      db,
      productionRegistryRow.organization_id,
      productionRegistryRow.source_name,
      productionRegistryRow.source_url,
      [...productionRegistryRow.permitted_fields, "tender_status"],
    );
  } catch (error) {
    message = error instanceof Error ? error.message : String(error);
  }
  assertEquals(message.includes("returned no registry identity"), true);
  assertEquals(db.calls, 1);
});

Deno.test("CanadaBuys preflight fails closed on database authorization errors", async () => {
  const db = {
    rpc() {
      return Promise.resolve({ data: null, error: { message: "permission denied" } });
    },
  };
  let message = "";
  try {
    await assertScheduledSourceAllowed(
      db,
      productionRegistryRow.organization_id,
      productionRegistryRow.source_name,
      productionRegistryRow.source_url,
      productionRegistryRow.permitted_fields,
    );
  } catch (error) {
    message = error instanceof Error ? error.message : String(error);
  }
  assertEquals(message.includes("permission denied"), true);
});

Deno.test("CanadaBuys preflight rejects an empty field scope before making an RPC", async () => {
  let calls = 0;
  const db = { rpc() { calls++; return Promise.resolve({ data: productionRegistryRow.id, error: null }); } };
  let message = "";
  try {
    await assertScheduledSourceAllowed(
      db,
      productionRegistryRow.organization_id,
      productionRegistryRow.source_name,
      productionRegistryRow.source_url,
      [],
    );
  } catch (error) {
    message = error instanceof Error ? error.message : String(error);
  }
  assertEquals(message.includes("non-empty source field scope"), true);
  assertEquals(calls, 0);
});

Deno.test("CanadaBuys preflight rejects blank field names before making an RPC", async () => {
  let calls = 0;
  const db = { rpc() { calls++; return Promise.resolve({ data: productionRegistryRow.id, error: null }); } };
  let message = "";
  try {
    await assertScheduledSourceAllowed(
      db,
      productionRegistryRow.organization_id,
      productionRegistryRow.source_name,
      productionRegistryRow.source_url,
      ["notice_title", "   "],
    );
  } catch (error) {
    message = error instanceof Error ? error.message : String(error);
  }
  assertEquals(message.includes("non-empty source field scope"), true);
  assertEquals(calls, 0);
});
