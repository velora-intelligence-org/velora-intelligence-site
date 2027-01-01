import { withSupabase } from "npm:@supabase/server@1";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE_NAME = "CanadaBuys — Open Tender Notices CSV";
const SOURCE_URL = "https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv";
const json = (body: unknown, status = 200) => Response.json(body, { status });

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return json({ error: "POST required." }, 405);
    const db = ctx.supabaseAdmin;
    const startedAt = new Date().toISOString();
    const { data: source } = await db.from("velora_global_source_intake")
      .select("id")
      .eq("organization_id", ORG_ID)
      .eq("source_name", SOURCE_NAME)
      .eq("source_url", SOURCE_URL)
      .maybeSingle();
    const message = "This legacy reconciliation endpoint is retired. The rights-gated single-fetch connector is the only permitted CanadaBuys execution path.";
    if (source?.id) {
      await db.from("velora_source_connector_runs").insert({
        organization_id: ORG_ID,
        source_id: source.id,
        run_kind: "csv_reconcile",
        integration_method: "csv",
        outcome: "blocked",
        http_status: null,
        content_type: null,
        probe_bytes: null,
        error_message: message,
        started_at: startedAt,
        completed_at: new Date().toISOString(),
        metadata: {
          external_fetch_performed: false,
          blocked_before_external_request: true,
          replacement_connector: "velora-canadabuys-csv-connector",
        },
      });
    }
    return json({
      ok: false,
      outcome: "blocked_legacy_endpoint",
      external_fetch_performed: false,
      error: message,
      note: "No external request, reconciliation, bid submission, outreach or payment was performed.",
    }, 409);
  }),
};
