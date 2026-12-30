import { withSupabase } from "npm:@supabase/server@1";
import { parseCanadaBuysCsv, parseCanadaBuysDeadline, reconcileExistingRecords, isCanadaBuysClaimDue } from "./csv-utils.ts";

const ORG_ID="fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE_NAME="CanadaBuys — Open Tender Notices CSV";
const REGISTRY_NAME="CanadaBuys federal tender opportunities";
const CSV_URL="https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv";
const LICENCE="Contains information licensed under the Open Government Licence – Canada.";
const REQUIRED_ACTIONS=["discover","ingest","read_public_records","verify_current_status"];
const REQUIRED_FIELDS=["notice_title","buyer","publication_date","closing_date","notice_url","reference_number","solicitation_number","tender_status","procurement_category"];
const MIN_REFRESH_MINUTES=1440;
const MAX_BYTES=10_000_000;
const BATCH_SIZE=100;
const json=(body:unknown,status=200)=>Response.json(body,{status});

function iso(value:string):string|null {
  const v=String(value||"").trim();
  if(!v)return null;
  const d=new Date(v);
  return Number.isNaN(d.getTime())?null:d.toISOString();
}
function safeUrl(value:string):string|null {
  try {
    const u=new URL(value);
    if(u.protocol!=="https:"||u.hostname.toLowerCase()!=="canadabuys.canada.ca"||u.username||u.password)return null;
    u.hash="";
    return u.toString();
  } catch { return null; }
}
function normalizeReference(value:string){return String(value||"").trim().toUpperCase().replace(/\s+/g,"");}

async function loadExisting(db:any) {
  const result:any[]=[];
  const pageSize=250;
  for(let offset=0;offset<2500;offset+=pageSize){
    const {data,error}=await db.from("sector_opportunities")
      .select("id,source_record_id,source_reference_id,title")
      .eq("organization_id",ORG_ID).eq("source_name",SOURCE_NAME)
      .order("created_at",{ascending:true}).range(offset,offset+pageSize-1);
    if(error)throw new Error("Existing CanadaBuys records could not be loaded: "+error.message);
    result.push(...(data||[]));
    if(!data||data.length<pageSize)break;
  }
  return result;
}

async function assertSourceRightsAndClaim(db:any) {
  const {data:intake,error:intakeError}=await db.from("velora_global_source_intake")
    .select("id,organization_id,source_name,source_url,source_kind,access_mode,auth_required,rights_status,automation_allowed,permitted_actions,refresh_interval_minutes,status,connector_state,consecutive_failures,last_checked_at,next_check_at")
    .eq("organization_id",ORG_ID).eq("source_name",SOURCE_NAME).eq("source_url",CSV_URL).maybeSingle();
  if(intakeError||!intake)throw new Error("CanadaBuys source-intake authorization record is unavailable.");
  const actions=new Set<string>(Array.isArray(intake.permitted_actions)?intake.permitted_actions:[]);
  if(intake.source_kind!=="dataset"||intake.access_mode!=="public_feed"||intake.auth_required!==false||intake.rights_status!=="permitted"||intake.automation_allowed!==true||intake.status!=="connected"||
     REQUIRED_ACTIONS.some(action=>!actions.has(action))){
    throw new Error("CanadaBuys source-intake rights do not authorize automated import and current-status verification.");
  }
  if(intake.source_url!==CSV_URL)throw new Error("CanadaBuys source URL differs from the approved registry URL.");
  const refreshMinutes=Number(intake.refresh_interval_minutes||0);
  if(!Number.isFinite(refreshMinutes)||refreshMinutes<MIN_REFRESH_MINUTES)
    throw new Error("CanadaBuys refresh interval is below the approved daily source cadence.");

  const {data:registry,error:registryError}=await db.from("sector_source_registry")
    .select("id,source_name,source_url,access_mode,enabled,rights_status,permitted_fields,refresh_interval_minutes,terms_url")
    .eq("organization_id",ORG_ID).eq("source_name",REGISTRY_NAME).eq("source_url",CSV_URL).maybeSingle();
  if(registryError||!registry)throw new Error("CanadaBuys source-rights registry record is unavailable.");
  const fields=new Set<string>(Array.isArray(registry.permitted_fields)?registry.permitted_fields:[]);
  if(registry.enabled!==true||registry.rights_status!=="open_data"||registry.access_mode!=="public_no_key"||
     REQUIRED_FIELDS.some(field=>!fields.has(field))){
    throw new Error("CanadaBuys field-scope registry does not authorize every field used by this adapter.");
  }
  if(Number(registry.refresh_interval_minutes||0)<MIN_REFRESH_MINUTES)
    throw new Error("CanadaBuys source registry refresh interval is below the daily dataset cadence.");
  let registryHost="";
  try{registryHost=new URL(registry.source_url).hostname.toLowerCase();}catch{}
  if(registryHost!=="canadabuys.canada.ca")throw new Error("CanadaBuys registry host does not match the official source.");

  const now=Date.now();
  if(!isCanadaBuysClaimDue({connectorState:intake.connector_state,nextCheckAt:intake.next_check_at,
    lastCheckedAt:intake.last_checked_at,refreshMinutes,nowMs:now})){
    return {due:false,intake,registry,refreshMinutes,sourceId:intake.id};
  }
  const startedAt=new Date(now).toISOString();
  const leaseExpiresAt=new Date(now+30*60_000).toISOString();
  const scheduledNextCheckAt=new Date(now+refreshMinutes*60_000).toISOString();
  let claim=db.from("velora_global_source_intake").update({
    connector_state:"running",last_checked_at:startedAt,next_check_at:leaseExpiresAt,last_error:null,updated_at:startedAt
  }).eq("id",intake.id).eq("organization_id",ORG_ID);
  claim=claim.or("next_check_at.is.null,next_check_at.lte."+startedAt);
  const {data:claimed,error:claimError}=await claim.select("id").maybeSingle();
  if(claimError||!claimed)return {due:false,intake,registry,refreshMinutes};
  return {due:true,intake,registry,refreshMinutes,startedAt,leaseExpiresAt,scheduledNextCheckAt,sourceId:intake.id};
}


async function renewClaim(db:any,claim:any) {
  const renewedAt=new Date();
  const nextLease=new Date(renewedAt.getTime()+30*60_000).toISOString();
  const {data,error}=await db.from("velora_global_source_intake").update({
    next_check_at:nextLease,updated_at:renewedAt.toISOString()
  }).eq("id",claim.sourceId).eq("organization_id",ORG_ID)
    .eq("connector_state","running").eq("next_check_at",claim.leaseExpiresAt)
    .select("id").maybeSingle();
  if(error||!data)throw new Error("CanadaBuys claim lease was lost; the worker stopped before further writes.");
  claim.leaseExpiresAt=nextLease;
}

async function fetchDataset() {
  const controller=new AbortController();
  const timer=setTimeout(()=>controller.abort(),20_000);
  try {
    const response=await fetch(CSV_URL,{redirect:"manual",signal:controller.signal,headers:{
      "User-Agent":"Velora-CanadaBuys-Connector/1.0","Accept":"text/csv"
    }});
    if(response.status>=300&&response.status<400){
      await response.body?.cancel().catch(()=>{});
      throw new Error("CanadaBuys redirect blocked; no records were verified.");
    }
    if(!response.ok)throw new Error("CanadaBuys returned HTTP "+response.status);
    const contentType=response.headers.get("content-type")||"unknown";
    const reader=response.body?.getReader();
    if(!reader)throw new Error("CanadaBuys response body was empty.");
    const chunks:Uint8Array[]=[];let total=0;
    while(true){
      const part=await reader.read();if(part.done)break;
      chunks.push(part.value);total+=part.value.length;
      if(total>MAX_BYTES){await reader.cancel().catch(()=>{});throw new Error("CanadaBuys CSV exceeded the 10 MB safety cap.");}
    }
    const bytes=new Uint8Array(total);let offset=0;
    for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.length;}
    return {status:response.status,contentType,bytes:total,text:new TextDecoder("utf-8").decode(bytes).replace(/^\uFEFF/,"")};
  } finally {clearTimeout(timer);}
}

export default {fetch:withSupabase({auth:"secret:velora_scheduler"},async(req,ctx)=>{
  if(req.method!=="POST")return json({error:"POST required."},405);
  const db=ctx.supabaseAdmin;
  let body:{commit?:boolean}={};
  try {
    const parsed=await req.json();
    if(parsed&&typeof parsed==="object"&&!Array.isArray(parsed))body=parsed as {commit?:boolean};
  } catch {/* empty body is a cached dry run */}
  if(body.commit!==true){
    const {data:intake}=await db.from("velora_global_source_intake")
      .select("status,last_success_at,last_import_at,last_import_count,next_check_at,refresh_interval_minutes,adapter_config")
      .eq("organization_id",ORG_ID).eq("source_name",SOURCE_NAME).eq("source_url",CSV_URL).maybeSingle();
    return json({ok:true,dry_run:true,external_fetch_performed:false,outcome:"cached_preview_only",
      last_success_at:intake?.last_success_at||null,last_import_at:intake?.last_import_at||null,
      last_import_count:intake?.last_import_count||0,next_check_at:intake?.next_check_at||null,
      refresh_interval_minutes:intake?.refresh_interval_minutes||null,
      licence:LICENCE,note:"No external request was made. Set commit=true only for the scheduled daily import-and-reconcile run."});
  }

  let claim:any=null;
  let sourceId:string|null=null;
  let externalFetchPerformed=false;
  const startedAt=new Date().toISOString();
  try {
    claim=await assertSourceRightsAndClaim(db);
    sourceId=claim.sourceId;
    if(!claim.due)return json({ok:true,dry_run:false,external_fetch_performed:false,outcome:"not_due",
      next_check_at:claim.intake?.next_check_at||null,refresh_interval_minutes:claim.refreshMinutes||null,
      note:"The approved source refresh interval has not elapsed; no external request was made."});
    await renewClaim(db,claim);
    externalFetchPerformed=true;
    const dataset=await fetchDataset();
    const parsed=parseCanadaBuysCsv(dataset.text);
    await renewClaim(db,claim);
    const nowMs=Date.now();
    const open=parsed.records.filter(record=>{
      const deadline=parseCanadaBuysDeadline(record.deadline);
      return /^(open|ouvert)$/i.test(record.status.trim())&&deadline!==null&&Date.parse(deadline)>nowMs;
    });
    const rows=open.map(record=>{
      const reference=record.referenceNumber||record.solicitationNumber;
      const solicitation=record.solicitationNumber||record.referenceNumber;
      return {
        organization_id:ORG_ID,created_by:null,
        sector:"public_sector",opportunity_type:"Canada federal procurement notice — review required",
        title:record.title.slice(0,500),
        description:("Official CanadaBuys tender notice. Review the linked original notice and amendments for full details.\nBuyer: "+record.buyer+"\nProcurement category: "+record.category+"\nSource licence: "+LICENCE).slice(0,12000),
        published_at:iso(record.published),deadline_at:parseCanadaBuysDeadline(record.deadline),
        source_name:SOURCE_NAME,source_url:safeUrl(record.url||"")||CSV_URL,
        evidence_excerpt:(record.title+" Buyer: "+record.buyer+" Category: "+record.category).slice(0,4000),
        evidence_captured_at:claim.startedAt,source_record_id:reference,source_reference_id:solicitation,
        status:"new",eligibility_status:"unknown",current_status_verification:"unverified",
        current_status_checked_at:null,source_verified:false,match_score:0,
        match_explanation:{adapter:"canadabuys_csv_v2_single_fetch",licence:"Open Government Licence - Canada",
          eligibility_verified:false,current_status_verified:false},
        duplicate_key:"canadabuys:"+normalizeReference(reference),
        next_action:"Inspect the official notice and amendments, then assess supplier eligibility; no bid submission is authorized."
      };
    });
    let inserted=0;
    for(let offset=0;offset<rows.length;offset+=100){
      await renewClaim(db,claim);
      const batch=rows.slice(offset,offset+100);
      const {data,error}=await db.from("sector_opportunities")
        .upsert(batch,{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");
      if(error)throw new Error("CanadaBuys opportunity import batch failed: "+error.message);
      inserted+=(data||[]).length;
    }

    const existing=await loadExisting(db);
    const reconciliation=reconcileExistingRecords(existing,parsed.records,Date.now());
    let updated=0,verifiedOpen=0,verifiedNotOpen=0;
    for(let offset=0;offset<reconciliation.matches.length;offset+=BATCH_SIZE){
      await renewClaim(db,claim);
      const batch=reconciliation.matches.slice(offset,offset+BATCH_SIZE);
      const {data,error}=await db.rpc("velora_reconcile_canadabuys_records",{
        p_rows:batch,p_http_status:dataset.status,p_content_type:dataset.contentType
      });
      if(error)throw new Error("CanadaBuys status-reconciliation batch failed: "+error.message);
      const result=typeof data==="string"?JSON.parse(data):data;
      updated+=Number(result?.updated||0);
      verifiedOpen+=Number(result?.verified_open||0);
      verifiedNotOpen+=Number(result?.verified_not_open||0);
    }
    const completedAt=new Date().toISOString();
    const metadata={records_parsed:parsed.records.length,open_rows:open.length,records_inserted:inserted,
      existing_records:existing.length,matched_records:reconciliation.matches.length,updated_records:updated,
      verified_open:verifiedOpen,verified_not_open:verifiedNotOpen,unmatched_records:reconciliation.unmatched,inconclusive_records:reconciliation.inconclusive,
      title_mismatches:reconciliation.titleMismatches,eligibility_verified:false,current_status_reconciliation_performed:true,
      external_fetch_count:1,source_rights_preflight:true,source_action_verified:true,licence:LICENCE};
    await renewClaim(db,claim);
    const {data:intakeUpdated,error:intakeUpdateError}=await db.from("velora_global_source_intake").update({
      status:"connected",connector_state:"connected",detected_integration_method:"csv",
      last_success_at:completedAt,last_http_status:dataset.status,last_content_type:dataset.contentType,
      last_probe_bytes:dataset.bytes,last_error:null,consecutive_failures:0,adapter_tested_at:completedAt,
      last_import_at:completedAt,last_import_count:inserted,next_check_at:claim.scheduledNextCheckAt,updated_at:completedAt
      ,adapter_config:{format:"csv",parser:"canadabuys_csv_v2_single_fetch",licence:"Open Government Licence - Canada",
        last_reconciliation:metadata}
    }).eq("id",claim.sourceId).eq("organization_id",ORG_ID)
      .eq("connector_state","running").eq("next_check_at",claim.leaseExpiresAt).select("id").maybeSingle();
    if(intakeUpdateError||!intakeUpdated)throw new Error("Source-intake success state could not be saved because the claim lease was lost or the update failed.");
    const {error:registryUpdateError}=await db.from("sector_source_registry")
      .update({last_checked_at:claim.startedAt,last_success_at:completedAt,updated_at:completedAt}).eq("id",claim.registry.id);
    if(registryUpdateError)throw new Error("Source-registry success state could not be saved: "+registryUpdateError.message);
    const {error:logError}=await db.from("velora_source_connector_runs").insert({
      organization_id:ORG_ID,source_id:claim.sourceId,run_kind:"csv_import_reconcile",integration_method:"csv",
      outcome:"connected",http_status:dataset.status,content_type:dataset.contentType,probe_bytes:dataset.bytes,
      error_message:null,started_at:claim.startedAt,completed_at:completedAt,metadata
    });
    if(logError)throw new Error("Records were processed but source-run audit logging failed: "+logError.message);
    return json({ok:true,dry_run:false,external_fetch_performed:true,external_fetch_count:1,outcome:"connected",
      http_status:dataset.status,bytes:dataset.bytes,records_parsed:parsed.records.length,open_rows:open.length,
      records_inserted:inserted,matched_records:reconciliation.matches.length,updated_records:updated,
      verified_open:verifiedOpen,verified_not_open:verifiedNotOpen,unmatched_records:reconciliation.unmatched,inconclusive_records:reconciliation.inconclusive,
      title_mismatches:reconciliation.titleMismatches,eligibility_verified:false,next_check_at:claim.scheduledNextCheckAt,
      licence:LICENCE,note:"One official CSV download performed both import and current-status reconciliation. Supplier eligibility and bidding permission were not verified."});
  } catch(error) {
    const message=String((error as Error)?.message||error).slice(0,800);
    const blockedBeforeFetch=!externalFetchPerformed&&/rights|registry|permission|field-scope|authorization|refresh interval|source URL/i.test(message);
    if(claim?.due){
      const failureCount=(Number(claim.intake?.consecutive_failures)||0)+1;
      // The daily success cadence must not suppress retries after a failed run.
      // Clear the attempt timestamp and schedule bounded exponential backoff:
      // 15m, 30m, 60m, ... up to 24h. The next_check_at gate controls retry.
      const retryAfterMinutes=Math.min(1440,15*2**Math.min(failureCount-1,7));
      const failedAt=new Date();
      const retryAt=new Date(failedAt.getTime()+retryAfterMinutes*60_000).toISOString();
      const {data:failedClaim}=await db.from("velora_global_source_intake").update({
        connector_state:"error",last_error:message,consecutive_failures:failureCount,
        last_checked_at:null,next_check_at:retryAt,updated_at:failedAt.toISOString()
      }).eq("id",claim.sourceId).eq("organization_id",ORG_ID)
        .eq("connector_state","running").eq("next_check_at",claim.leaseExpiresAt).select("id").maybeSingle();
      if(failedClaim)await db.from("velora_source_connector_runs").insert({
        organization_id:ORG_ID,source_id:claim.sourceId,run_kind:"csv_import_reconcile",
        integration_method:"csv",outcome:"error",http_status:null,content_type:null,probe_bytes:null,
        error_message:message,started_at:claim.startedAt||startedAt,completed_at:failedAt.toISOString(),
        metadata:{external_fetch_count:externalFetchPerformed?1:0,
          source_rights_preflight:true,eligibility_verified:false,retry_after_minutes:retryAfterMinutes}
      });
    }
    if(!sourceId){
      const {data:source}=await db.from("velora_global_source_intake").select("id")
        .eq("organization_id",ORG_ID).eq("source_name",SOURCE_NAME).eq("source_url",CSV_URL).maybeSingle();
      sourceId=source?.id||null;
    }
    if(!claim?.due&&!externalFetchPerformed&&sourceId){
      await db.from("velora_source_connector_runs").insert({
        organization_id:ORG_ID,source_id:sourceId,run_kind:"csv_import_reconcile",
        integration_method:"csv",outcome:"blocked",http_status:null,content_type:null,probe_bytes:null,
        error_message:message,started_at:startedAt,completed_at:new Date().toISOString(),
        metadata:{external_fetch_count:0,source_rights_preflight:true,blocked_before_external_request:true}
      });
    }
    return json({ok:false,error:message,external_fetch_performed:externalFetchPerformed,
      note:"No bid submission, outreach, payment or supplier eligibility decision was made."},blockedBeforeFetch?409:500);
  }
})};
