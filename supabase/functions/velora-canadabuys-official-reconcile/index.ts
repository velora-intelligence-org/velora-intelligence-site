import { withSupabase } from "npm:@supabase/server@1";

const json=(body:unknown,status=200)=>Response.json(body,{status});

export default {fetch:withSupabase({auth:"secret:velora_scheduler"},async(req,ctx)=>{
  if(req.method!=="POST") return json({error:"POST required."},405);
  // Reconciliation now runs inside the daily CSV importer using the same downloaded payload.
  // A second fetch would violate the source's single-fetch refresh policy.
  const db=ctx.supabaseAdmin;
  const now=new Date().toISOString();
  const {data:source}=await db.from("velora_global_source_intake").select("id")
    .eq("organization_id","fe577b61-ce5a-4a47-9663-32cf9a19b2d7")
    .eq("source_name","CanadaBuys — Open Tender Notices CSV")
    .eq("source_url","https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv")
    .maybeSingle();
  if(!source?.id) return json({ok:false,outcome:"blocked_single_fetch_policy",external_fetch_performed:false},409);
  const {error}=await db.from("velora_source_connector_runs").insert({
    organization_id:"fe577b61-ce5a-4a47-9663-32cf9a19b2d7",
    source_id:source.id,
    run_kind:"csv_reconcile",
    integration_method:"csv",
    outcome:"blocked",
    http_status:null,
    content_type:null,
    probe_bytes:null,
    error_message:"Separate reconciliation fetch disabled; the daily CSV connector performs import and status reconciliation from one download.",
    started_at:now,
    completed_at:now,
    metadata:{external_fetch_performed:false,reason:"single_fetch_policy",eligibility_verified:false}
  });
  if(error) return json({ok:false,outcome:"blocked_single_fetch_policy",external_fetch_performed:false,
    error:"Could not write blocked-run telemetry."},503);
  return json({ok:false,outcome:"blocked_single_fetch_policy",external_fetch_performed:false,
    message:"Use velora-canadabuys-csv-connector; it performs the daily import and status reconciliation from one official CSV download."},409);
})};
