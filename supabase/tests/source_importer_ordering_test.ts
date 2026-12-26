function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

Deno.test("TED registry health follows opportunity, cursor and run persistence", async () => {
  const source = await Deno.readTextFile(
    new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url),
  );
  const opportunityWrite = source.indexOf('.from("sector_opportunities")');
  const cursorWrite = source.indexOf('.from("ted_iteration_state").update(stateUpdate)');
  const runSuccess = source.indexOf('status: "succeeded", fetched_count: notices.length');
  const registryHealth = source.indexOf('.update({ health_status: "healthy"');

  assert(opportunityWrite >= 0, "opportunity persistence call exists");
  assert(cursorWrite > opportunityWrite, "cursor state is persisted after opportunity writes");
  assert(runSuccess > cursorWrite, "source-run success is recorded after cursor state");
  assert(registryHealth > runSuccess, "registry health is updated only after the run is finalized");
});

Deno.test("TED health updates preserve administrator-controlled permission fields", async () => {
  const source = await Deno.readTextFile(
    new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url),
  );
  const start = source.indexOf('.update({ health_status: "healthy"');
  const end = source.indexOf('.select("id").maybeSingle()', start);
  const updateBlock = source.slice(start, end);

  assert(start >= 0 && end > start, "bounded registry health update exists");
  assert(!updateBlock.includes("enabled:"), "health update does not set enabled");
  assert(!updateBlock.includes("rights_status:"), "health update does not set rights status");
  assert(updateBlock.includes('.eq("enabled", true)'), "health update rechecks source enablement");
  assert(updateBlock.includes('.eq("rights_status", "open_data")'), "health update rechecks approved rights");
});

Deno.test("TED only degrades registry health for publisher fetch/response failures", async () => {
  const source = await Deno.readTextFile(
    new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url),
  );
  const conditional = source.indexOf("if (publisherFetchFailed)");
  const degraded = source.indexOf('health_status: "degraded"');
  assert(conditional >= 0 && degraded > conditional, "degraded health update is guarded by publisher failure");
  assert(!source.includes("enabled: false"), "catch path does not disable the source");
});

Deno.test("World Bank provenance RPC follows persistence and run finalization", async () => {
  const source = await Deno.readTextFile(
    new URL("../functions/velora-scheduled-worldbank-discovery/index.ts", import.meta.url),
  );
  const opportunityWrite = source.indexOf('.from("sector_opportunities")');
  const runSuccess = source.indexOf('status:"succeeded",fetched_count:records.length');
  const provenanceCall = source.indexOf('p_notices: verificationNotices');

  assert(opportunityWrite >= 0, "opportunity persistence call exists");
  assert(runSuccess > opportunityWrite, "source-run success follows opportunity persistence");
  assert(provenanceCall > runSuccess, "provenance RPC follows successful run finalization");
  assert(!source.includes("p_notice_ids:"), "legacy ID-only RPC is not called");
  assert(
    source.includes('startsWith("https://projects.worldbank.org/")'),
    "only official World Bank notice URLs are submitted for provenance confirmation",
  );
});
