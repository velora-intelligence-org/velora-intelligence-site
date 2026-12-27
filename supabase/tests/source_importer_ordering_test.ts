import { captureRunLedgerFailure } from "../functions/velora-scheduled-ted-discovery/run-ledger.ts";
import { hasDiscoveryPermission } from "../functions/velora-discovery-dispatcher/protected-importer.ts";

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

Deno.test("TED finalization uses one atomic RPC after opportunity and evidence persistence", async () => {
  const source = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  const opportunityWrite = source.indexOf('.from("sector_opportunities")');
  const signing = source.indexOf("await signSourceRunManifest");
  const finalizer = source.indexOf('db.rpc("finalize_ted_import_run_attested"');
  assert(opportunityWrite >= 0 && signing > opportunityWrite && finalizer > signing, "TED order is opportunity persistence, HMAC signing, then atomic attested finalization");
  assert(source.includes("sourceRegistryId: sourceGate.id") && source.includes("p_fields: attestationFields"), "TED signature is bound to the exact selected registry and passed to the database");
  assert(!source.includes('.update({ health_status: "healthy"'), "TED registry health is not separately committed");
  assert(!source.includes(".update(stateUpdate)"), "TED cursor is not separately committed");
  assert(!source.includes('status: "succeeded", fetched_count: notices.length'), "TED run success is not separately committed");
});

Deno.test("TED finalizer receives the lease fence and all cursor and run counters", async () => {
  const source = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  for (const field of ["p_run_id: runId","p_state_id: state.id","p_lease_updated_at: leaseUpdatedAt","p_iteration_next_token: token","p_pages_fetched: stateUpdate.pages_fetched","p_iteration_status: stateUpdate.status","p_inserted_count: inserted"]) {
    assert(source.includes(field), "TED finalizer passes " + field);
  }
  assert(source.includes("if (!runId || !leaseUpdatedAt)"), "TED refuses to finalize without a run and lease fence");
});

Deno.test("TED health finalization cannot change administrator-controlled source permissions", async () => {
  const source = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  assert(source.includes('db.rpc("finalize_ted_import_run_attested"'), "TED health is delegated to guarded database finalizer");
  assert(!source.includes("enabled: false"), "TED importer does not disable the source");
  assert(!source.includes("rights_status:"), "TED importer does not change source rights");
});

Deno.test("World Bank provenance and run success use one atomic RPC", async () => {
  const source = await Deno.readTextFile(new URL("../functions/velora-scheduled-worldbank-discovery/index.ts", import.meta.url));
  const opportunityWrite = source.indexOf('.from("sector_opportunities")');
  const signing = source.indexOf("await signSourceRunManifest");
  const finalizer = source.indexOf('db.rpc("finalize_worldbank_import_run_attested"');
  assert(opportunityWrite >= 0 && signing > opportunityWrite && finalizer > signing, "World Bank order is opportunity persistence, HMAC signing, then atomic attested finalization");
  assert(source.includes("sourceRegistryId:permission.id") && source.includes("p_fields:attestationFields"), "World Bank signature is bound to the exact selected registry and passed to the database");
  assert(!source.includes('db.rpc("mark_worldbank_source_verified"'), "World Bank provenance is not separately committed");
  assert(!source.includes('status:"succeeded",fetched_count:records.length'), "World Bank run success is not separately committed");
  assert(source.includes('startsWith("https://projects.worldbank.org/")'), "only official World Bank URLs are considered");
});

Deno.test("World Bank finalizer receives publisher evidence and run counters", async () => {
  const source = await Deno.readTextFile(new URL("../functions/velora-scheduled-worldbank-discovery/index.ts", import.meta.url));
  for (const field of ["p_run_id:runId","p_notices:verificationNotices","p_fetched_count:records.length","p_inserted_count:inserted","p_result_summary:"]) {
    assert(source.includes(field), "World Bank finalizer passes " + field);
  }
  assert(source.includes("const sourceVerifiedCount=Number(finalized.source_verified_count??0)"), "response reports the committed provenance count");
});

Deno.test("TED lease prevents overlapping workers and permits stale recovery", async () => {
  const source = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  const lease = source.indexOf("const leaseMs = 15 * 60 * 1000");
  const staleCheck = source.indexOf("Date.now() - lastUpdatedAt < leaseMs");
  const compareAndSet = source.indexOf('.eq("id", state.id).eq("status", "running").eq("updated_at", state.updated_at)');
  const pageRequest = source.indexOf("const requestPage = async");
  assert(lease >= 0 && staleCheck > lease && compareAndSet > staleCheck && pageRequest > compareAndSet, "TED claims stale iteration with a compare-and-set before publisher requests");
  assert(source.includes("leaseUpdatedAt = String(state.updated_at)"), "TED retains the claimed lease timestamp as a fencing token");
});

Deno.test("TED scheduled importer stays within bounded runtime", async () => {
  const source = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  assert(source.includes("AbortSignal.timeout(20000)"), "TED requests have a timeout");
  assert(source.includes("batchPage < 3"), "TED processes at most three sequential pages per invocation");
});

Deno.test("TED and World Bank preserve original importer failures when compensation fails", async () => {
  const ted = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  const wb = await Deno.readTextFile(new URL("../functions/velora-scheduled-worldbank-discovery/index.ts", import.meta.url));
  assert(ted.includes("captureRunLedgerFailure") && ted.includes("run_ledger_update_error: runLedgerFailure"), "TED exposes secondary ledger update failure");
  assert(wb.includes("captureRunLedgerFailure") && wb.includes("run_ledger_update_error:runLedgerFailure"), "World Bank exposes secondary ledger update failure");
  assert(ted.includes('.eq("id", runId).eq("status", "running")'), "TED failure compensation cannot overwrite a committed success");
  assert(wb.includes('.eq("id",runId).eq("status","running")'), "World Bank failure compensation cannot overwrite a committed success");
});

Deno.test("TED run-ledger compensation helper captures returned and rejected errors", async () => {
  const success = await captureRunLedgerFailure(() => Promise.resolve({ error: null, data: { id: "run-1" } }));
  const missing = await captureRunLedgerFailure(() => Promise.resolve({ error: null, data: null }));
  const returned = await captureRunLedgerFailure(() => Promise.resolve({ error: { message: "permission denied" }, data: null }));
  const rejected = await captureRunLedgerFailure(() => Promise.reject(new Error("network disconnected")));
  assert(success === null && missing === "Run-ledger update matched no row.", "compensation distinguishes success and zero-row updates");
  assert(returned === "permission denied" && rejected === "network disconnected", "compensation captures returned and rejected failures");
});

Deno.test("manual TED and World Bank discovery routes call only protected scheduled importers", async () => {
  const dispatcher = await Deno.readTextFile(new URL("../functions/velora-discovery-dispatcher/index.ts", import.meta.url));
  const tedLegacy = await Deno.readTextFile(new URL("../functions/velora-ted-procurement-import/index.ts", import.meta.url));
  const wbLegacy = await Deno.readTextFile(new URL("../functions/velora-worldbank-procurement-import/index.ts", import.meta.url));
  assert(dispatcher.includes('velora-scheduled-ted-discovery'), "TED manual discovery targets the protected scheduled importer");
  assert(dispatcher.includes('velora-scheduled-worldbank-discovery'), "World Bank manual discovery targets the protected scheduled importer");
  assert(!dispatcher.includes('velora-ted-procurement-import"'), "TED legacy importer is not an active dispatcher target");
  assert(!dispatcher.includes('velora-worldbank-procurement-import"'), "World Bank legacy importer is not an active dispatcher target");
  assert(dispatcher.includes('const SCHEDULER_KEY'), "protected importer credential is read server-side");
  assert(dispatcher.includes('headers: { "apikey": SCHEDULER_KEY'), "manual calls use the protected scheduler credential");
  assert(tedLegacy.includes("status: 410") && tedLegacy.includes("retired"), "TED legacy endpoint is retired");
  assert(wbLegacy.includes("status: 410") && wbLegacy.includes("retired"), "World Bank legacy endpoint is retired");
});

Deno.test("manual protected importers cannot report success without finalized ledger evidence", async () => {
  const dispatcher = await Deno.readTextFile(new URL("../functions/velora-discovery-dispatcher/index.ts", import.meta.url));
  const ted = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  const wb = await Deno.readTextFile(new URL("../functions/velora-scheduled-worldbank-discovery/index.ts", import.meta.url));
  assert(dispatcher.includes("confirmation = classifyProtectedImporterResult(response.ok, payload, run)"), "dispatcher requires protected result classification against the finalized ledger");
  assert(!dispatcher.includes("classifyProtectedImporterResult(response.ok, payload, null)"), "dispatcher does not run the ledger-required classifier before the ledger lookup");
  assert(dispatcher.includes('typeof payload?.run_id !== "string" || !payload.run_id'), "dispatcher validates the run ID before querying its ledger");
  assert(ted.includes("finalization_confirmed: true"), "TED finalizer writes an explicit confirmation marker");
  assert(wb.includes("finalization_confirmed:true"), "World Bank finalizer writes an explicit confirmation marker");
  const skipResponse = dispatcher.indexOf('if (payload?.ok === true && payload?.skipped === true && !payload?.error)');
  const httpFailure = dispatcher.indexOf('if (!response.ok || payload?.ok !== true || payload?.error)');
  assert(skipResponse >= 0 && httpFailure > skipResponse, "an explicit successful skip is recognized before HTTP failure handling");
  assert(dispatcher.includes('status: "skipped"'), "a skipped protected run is not represented as a successful import");
  assert(dispatcher.includes('const skipped = results.filter(r => r.status === "skipped").length'), "dispatcher counts intentional no-op skips separately");
  assert(dispatcher.includes('discovery_status: discoveryStatus'), "top-level response distinguishes skipped discovery from successful discovery");
  assert(dispatcher.includes('(succeeded + partial > 0 ? "succeeded" : "skipped")'), "all-skipped runs are not reported as discovery success");
  assert((await Deno.readTextFile(new URL("../functions/velora-discovery-dispatcher/protected-importer.ts", import.meta.url))).includes('typeof payload?.run_id !== "string"'), "missing protected run IDs fail closed");
});

Deno.test("manual dispatcher does not create an independent success ledger for protected imports", async () => {
  const dispatcher = await Deno.readTextFile(new URL("../functions/velora-discovery-dispatcher/index.ts", import.meta.url));
  const start = dispatcher.indexOf("async function runProtectedImporter");
  const end = dispatcher.indexOf("async function runImporter", start);
  const protectedPath = dispatcher.slice(start, end);
  assert(!protectedPath.includes('.from("sector_source_runs").insert'), "protected route relies on the scheduled importer's own run ledger");
  assert(protectedPath.includes("confirmation = classifyProtectedImporterResult(response.ok, payload, run)"), "protected route rejects failed or incomplete ledger state");
});


Deno.test("TED and World Bank can recover an enabled degraded source without bypassing rights gates", async () => {
  const ted = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  const wb = await Deno.readTextFile(new URL("../functions/velora-scheduled-worldbank-discovery/index.ts", import.meta.url));
  assert(ted.includes('!["healthy", "degraded"].includes(sourceGate.health_status)'), "TED allows a controlled retry of degraded sources");
  assert(wb.includes('!["healthy","degraded"].includes(permission.health_status)'), "World Bank allows a controlled retry of degraded sources");
  for (const source of [ted, wb]) {
    assert(source.includes('enabled !== true') || source.includes('enabled!==true'), "degraded recovery still requires the source to be enabled");
    assert(source.includes('rights_status !== "open_data"') || source.includes('rights_status!=="open_data"'), "degraded recovery still requires approved open-data rights");
  }
});


Deno.test("manual discovery dispatcher permits the current production Vercel origin", async () => {
  const source = await Deno.readTextFile(new URL("../functions/velora-discovery-dispatcher/index.ts", import.meta.url));
  assert(source.includes('const ORIGIN = "https://velora-intelligence-site.vercel.app"'), "dispatcher CORS and origin checks target the current production site");
  assert(!source.includes("https://odorhenry002.github.io"), "retired GitHub Pages origin is not the active dispatcher origin");
});

Deno.test("source inventory metadata migration creates documentation column before evidence-writer migration uses it", async () => {
  const metadataMigration = await Deno.readTextFile(new URL("../migrations/20261226120000_extend_global_source_inventory_metadata.sql", import.meta.url));
  const evidenceMigration = await Deno.readTextFile(new URL("../migrations/20261226150000_server_only_source_evidence_writer.sql", import.meta.url));
  assert(metadataMigration.includes("add column if not exists official_documentation_url text"), "ordered metadata migration creates the documentation column");
  assert(evidenceMigration.indexOf("update public.sector_source_registry") >= 0, "evidence-writer migration normalizes the existing registry row only after earlier timestamped migrations");
});

Deno.test("manual discovery requires the configured Velora workspace and owner or admin permission", () => {
  const orgId = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
  const org = { id: orgId, name: "VELORA INTELLIGENCE", owner_id: "owner-user" };
  assert(hasDiscoveryPermission(org, null, "owner-user", orgId), "workspace owner is authorized");
  assert(hasDiscoveryPermission(org, { role: "admin" }, "admin-user", orgId), "workspace admin is authorized");
  assert(!hasDiscoveryPermission(org, { role: "member" }, "member-user", orgId), "ordinary member is denied");
  assert(!hasDiscoveryPermission(org, null, "outsider-user", orgId), "non-member/non-owner is denied");
  assert(!hasDiscoveryPermission({ ...org, id: "other-org" }, { role: "admin" }, "admin-user", orgId), "mismatched workspace is denied");
  assert(!hasDiscoveryPermission({ ...org, name: "OTHER WORKSPACE" }, { role: "admin" }, "admin-user", orgId), "wrong workspace name is denied");
  assert(!hasDiscoveryPermission(org, { role: "viewer" }, "viewer-user", orgId), "viewer is denied");
});

Deno.test("manual dispatcher resolves only the configured workspace and checks operator role before any importer call", async () => {
  const source = await Deno.readTextFile(new URL("../functions/velora-discovery-dispatcher/index.ts", import.meta.url));
  const orgLookup = source.indexOf('.from("organizations")');
  const memberLookup = source.indexOf('.from("organization_members")');
  const permissionCheck = source.indexOf("hasDiscoveryPermission(org, membership, userData.user.id, ORG_ID)");
  const importerDispatch = source.indexOf("Promise.all(selected.map");
  assert(orgLookup >= 0 && memberLookup > orgLookup && permissionCheck > memberLookup && importerDispatch > permissionCheck, "workspace and role authorization precede importer execution");
  assert(source.includes('.eq("id", ORG_ID)'), "dispatcher resolves the configured organization by exact ID");
  assert(!source.includes("memberships[0]"), "dispatcher never falls back to an arbitrary membership");
  assert(source.includes('select("role").eq("organization_id", ORG_ID).eq("user_id", userData.user.id)'), "dispatcher checks the caller's role in the configured workspace");
});

Deno.test("TED and World Bank bind each source run to the exact enabled registry identity", async () => {
  const ted = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  const wb = await Deno.readTextFile(new URL("../functions/velora-scheduled-worldbank-discovery/index.ts", import.meta.url));
  assert(ted.includes('.select("id,enabled,rights_status,health_status,adapter_version")'), "TED preflight loads registry ID and adapter identity");
  assert(ted.includes("sourceGate.adapter_version !== ADAPTER_VERSION"), "TED fails closed on adapter-version drift");
  assert(ted.includes("source_registry_id: sourceGate.id"), "TED run is bound to the selected registry row");
  assert(wb.includes('.select("id,enabled,rights_status,health_status,adapter_version")'), "World Bank preflight loads registry ID and adapter identity");
  assert(wb.includes("permission?.adapter_version!==ADAPTER_VERSION"), "World Bank fails closed on adapter-version drift");
  assert(wb.includes("source_registry_id:permission.id"), "World Bank run is bound to the selected registry row");
});

Deno.test("TED and World Bank evidence digests use exact publisher response bytes", async () => {
  const ted = await Deno.readTextFile(new URL("../functions/velora-scheduled-ted-discovery/index.ts", import.meta.url));
  const wb = await Deno.readTextFile(new URL("../functions/velora-scheduled-worldbank-discovery/index.ts", import.meta.url));
  assert(ted.includes('sha256ResponsePages, signSourceRunManifest, sourceRunManifestFields'), "TED uses the shared raw-page digest and signing helpers");
  assert(ted.includes("new Uint8Array(await response.arrayBuffer())") && ted.includes("rawResponsePages.push(rawBytes)"), "TED captures each exact response page before parsing");
  assert(ted.includes("sha256ResponsePages(rawResponsePages)"), "TED hashes ordered raw page bytes, not parsed notices");
  assert(ted.indexOf("rawResponsePages.push(rawBytes)") < ted.indexOf("JSON.parse(raw)"), "TED retains exact bytes before parsing");
  assert(ted.indexOf("if (!response.ok)") < ted.indexOf("JSON.parse(raw)"), "TED rejects non-success HTTP status before parsing or evidence");
  assert(wb.includes('sha256ResponsePages, signSourceRunManifest, sourceRunManifestFields'), "World Bank uses the shared raw-page digest and signing helpers");
  assert(wb.includes("new Uint8Array(await response.arrayBuffer())") && wb.includes("rawResponsePages.push(rawBytes)"), "World Bank retains exact raw response bytes for every page");
  assert(wb.indexOf("rawResponsePages.push(rawBytes)") < wb.indexOf("JSON.parse(raw)"), "World Bank captures every page before parsing");
  assert(wb.includes("sha256ResponsePages(rawResponsePages)"), "World Bank hashes the ordered raw bytes from all pages");
  assert(wb.indexOf("if(!response.ok)") < wb.indexOf("JSON.parse(raw)"), "World Bank rejects non-success HTTP status before parsing or evidence");
  assert(!ted.includes("sha256Hex({ source: SOURCE") && !wb.includes("sha256Hex({ source: SOURCE"), "neither importer hashes reconstructed JSON as publisher evidence");
});
