import { assertCanadaBuysAllowed, assertOpportunityOriginAllowed, assertScheduledSourceAllowed } from "./source-rights-preflight.ts";

function assert(condition: unknown, message: string): asserts condition { if (!condition) throw new Error(message); }
async function rejects(promise: Promise<unknown>, message: string) {
  let failed = false; try { await promise; } catch { failed = true; }
  assert(failed, message);
}
Deno.test("scheduled source gate denies a permission revoked after a successful run", async () => {
  let publisherRequests = 0, opportunityWrites = 0, registryWrites = 0;
  const db = { rpc: async () => ({ data: null, error: { message: "source disabled or rights revoked" } }) };
  await rejects((async () => { await assertScheduledSourceAllowed(db, "org", "Source", "https://publisher.example/feed", ["title"]); publisherRequests++; opportunityWrites++; registryWrites++; })(),
    "revoked source must fail before publisher request or writes");
  assert(publisherRequests === 0 && opportunityWrites === 0 && registryWrites === 0, "revocation must prevent network, data, and registry writes");
});
Deno.test("CanadaBuys requires both intake authorization and registry permission", async () => {
  let rpcCalls = 0;
  const revokedIntake = { from: () => ({ select: () => ({ eq: () => ({ eq: () => ({ maybeSingle: async () => ({ data: { rights_status: "revoked", automation_allowed: false, auth_required: false, permitted_actions: [], adapter_config: {} }, error: null }) }) }) }) }), rpc: async () => { rpcCalls++; return { data: "id", error: null }; } };
  await rejects(assertCanadaBuysAllowed(revokedIntake, "org", "intake-id", "CanadaBuys federal tender opportunities", "https://canadabuys.canada.ca/feed.csv"),
    "revoked intake authorization must deny CanadaBuys");
  assert(rpcCalls === 0, "registry check must not be treated as a substitute for intake authorization");
  let registryDenied = false;
  const validIntake = { from: () => ({ select: () => ({ eq: () => ({ eq: () => ({ maybeSingle: async () => ({ data: { rights_status: "permitted", automation_allowed: true, auth_required: false, permitted_actions: ["ingest"], adapter_config: { format: "csv", parser: "canadabuys_csv_v1" } }, error: null }) }) }) }) }), rpc: async () => { registryDenied = true; return { data: null, error: { message: "registry revoked" } }; } };
  await rejects(assertCanadaBuysAllowed(validIntake, "org", "intake-id", "CanadaBuys federal tender opportunities", "https://canadabuys.canada.ca/feed.csv"),
    "revoked registry permission must deny CanadaBuys even when intake is permitted");
  assert(registryDenied, "both authorization sources must be checked");
});
Deno.test("opportunity verifier denies an origin whose registry rights were revoked", async () => {
  let publisherRequests = 0;
  const db = { from: () => ({ select: () => ({ eq: () => ({ eq: async () => ({ data: [{ source_url: "https://publisher.example/feed", enabled: false, rights_status: "revoked", access_mode: "public_no_key", health_status: "healthy", permitted_fields: ["title", "source_url"] }], error: null }) }) }) }) };
  await rejects((async () => { await assertOpportunityOriginAllowed(db, "org", "Publisher", "https://publisher.example/notices/1"); publisherRequests++; })(),
    "originating source revocation must deny per-opportunity verification");
  assert(publisherRequests === 0, "verifier must not fetch an opportunity URL after source revocation");
});
Deno.test("origin verifier rejects a cross-host opportunity URL", async () => {
  const db = { from: () => ({ select: () => ({ eq: () => ({ eq: async () => ({ data: [{ source_url: "https://publisher.example/feed", enabled: true, rights_status: "open_data", access_mode: "public_no_key", health_status: "healthy", permitted_fields: ["title", "source_url"] }], error: null }) }) }) }) };
  await rejects(assertOpportunityOriginAllowed(db, "org", "Publisher", "https://attacker.example/notice"), "cross-host URL must be denied");
});
