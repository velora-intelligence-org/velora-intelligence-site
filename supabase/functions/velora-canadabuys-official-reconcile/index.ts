import { withSupabase } from "npm:@supabase/server@1";
import { parseCanadaBuysCsv, reconcileExistingRecords } from "./csv-utils.ts";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";
import { assertGlobalSourceIntakeAllowed } from "../_shared/source-intake-preflight.ts";
const ORG_ID="fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE_ID="74766e20-30b4-48e5-9360-f59a970c10c3";
const INTAKE_SOURCE_NAME="CanadaBuys — Open Tender Notices CSV";
const REGISTRY_SOURCE_NAME="CanadaBuys federal tender opportunities";
const REGISTRY_PERMITTED_FIELDS=["notice_title","buyer","publication_date","closing_date","notice_url"];
const CSV_URL="https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv";

const MAX_BYTES=20*1024*1024;
const BATCH_SIZE=100;
const json=(body:unknown,status=200)=>Response.json(body,{status});

async function fetchDataset(){
 const controller=new AbortController();const timer=setTimeout(()=>controller.abort(),30000);
 try{
  const response=await fetch(CSV_URL,{redirect:"manual",signal:controller.signal,headers:{
   "User-Agent":"Velora-CanadaBuys-Reconciliation/1.0",
   "Accept":"text/csv, application/octet-stream;q=0.9, */*;q=0.1"
  }});
  if(response.status>=300&&response.status<400){await response.body?.cancel().catch(()=>{});throw new Error("CanadaBuys redirect blocked; no verification was performed.");}
  if(!response.ok)throw new Error("CanadaBuys returned HTTP "+response.status);
  const contentType=response.headers.get("content-type")||"unknown";const reader=response.body?.getReader();
  if(!reader)throw new Error("CanadaBuys response body was empty.");
  const chunks:Uint8Array[]=[];let total=0;
  while(true){const part=await reader.read();if(part.done)break;chunks.push(part.value);total+=part.value.length;
   if(total>MAX_BYTES){await reader.cancel().catch(()=>{});throw new Error("CanadaBuys CSV exceeded the 20 MB safety cap.");}}
  const bytes=new Uint8Array(total);let offset=0;for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.length;}
  return {status:response.status,contentType,bytes:total,text:new TextDecoder("utf-8").decode(bytes).replace(/^\uFEFF/,"")};
 }finally{clearTimeout(timer);}
}
async function loadExisting(db:any){
 const result:any[]=[];const pageSize=250;
 for(let offset=0;offset<2500;offset+=pageSize){
  const {data,error}=await db.from("sector_opportunities").select("id,source_record_id,source_reference_id,title")
   .eq("organization_id",ORG_ID).eq("source_name",REGISTRY_SOURCE_NAME).order("created_at",{ascending:true}).range(offset,offset+pageSize-1);
  if(error)throw new Error("Existing CanadaBuys records could not be loaded: "+error.message);
  result.push(...(data||[]));if(!data||data.length<pageSize)break;
 }
 return result;
}
export default {fetch:withSupabase({auth:"secret:velora_scheduler"},async(req,ctx)=>{
 if(req.method!=="POST")return json({error:"POST required."},405);
 const startedAt=new Date().toISOString();const db=ctx.supabaseAdmin;
 let body:{commit?:boolean}={};try{body=await req.json();}catch{/* empty scheduler body is valid */}
 try{
  const intakeAuthorizationId=await assertGlobalSourceIntakeAllowed(db,ORG_ID,SOURCE_ID,INTAKE_SOURCE_NAME,CSV_URL,["ingest","read_public_records"]);
  const registryId=await assertScheduledSourceAllowed(db,ORG_ID,REGISTRY_SOURCE_NAME,CSV_URL,REGISTRY_PERMITTED_FIELDS);
  return json({ok:false,outcome:"adapter_scope_incompatible",source_intake_authorization_id:intakeAuthorizationId,source_registry_id:registryId,source_registry_name:REGISTRY_SOURCE_NAME,permitted_fields:REGISTRY_PERMITTED_FIELDS,note:"The existing reconciliation parser requires reference-number and tender-status fields that are not authorized by the production source registry. No CSV request or reconciliation was performed; replace the parser with a five-field URL-identity implementation before enabling this path."},409);
  const dataset=await fetchDataset();const parsed=parseCanadaBuysCsv(dataset.text);
  const existing=await loadExisting(db);
  const reconciliation=reconcileExistingRecords(existing,parsed.records,Date.now());
  const openCount=reconciliation.matches.filter(x=>x.is_open).length;
  const notOpenCount=reconciliation.matches.length-openCount;
  if(body.commit!==true)return json({
   ok:true,mode:"official_dataset_reconciliation",dry_run:true,http_status:dataset.status,content_type:dataset.contentType,
   bytes:dataset.bytes,rows_parsed:parsed.records.length,existing_records:existing.length,
   matched_records:reconciliation.matches.length,verified_open_candidates:openCount,
   verified_not_open_candidates:notOpenCount,unmatched_records:reconciliation.unmatched,
   title_mismatches:reconciliation.titleMismatches,sample_matches:reconciliation.matches.slice(0,10),
   note:"Dry run only. Both source-intake authorization and exact source-registry rights preflight passed; no records were changed.",source_intake_authorization_id:intakeAuthorizationId,source_registry_id:registryId
  });
  let updated=0;let verifiedOpen=0;let verifiedNotOpen=0;
  for(let offset=0;offset<reconciliation.matches.length;offset+=BATCH_SIZE){
   const batch=reconciliation.matches.slice(offset,offset+BATCH_SIZE);
   const {data,error}=await db.rpc("velora_reconcile_canadabuys_records",{p_rows:batch,p_http_status:dataset.status,p_content_type:dataset.contentType});
   if(error)throw new Error("CanadaBuys reconciliation batch failed: "+(error?.message??String(error)));
   const result=typeof data==="string"?JSON.parse(data):data;
   updated+=Number(result?.updated||0);verifiedOpen+=Number(result?.verified_open||0);verifiedNotOpen+=Number(result?.verified_not_open||0);
  }
  const completedAt=new Date().toISOString();
  const {error:logError}=await db.from("velora_source_connector_runs").insert({
   organization_id:ORG_ID,source_id:SOURCE_ID,run_kind:"csv_reconcile",integration_method:"csv",outcome:"connected",
   http_status:dataset.status,content_type:dataset.contentType,probe_bytes:dataset.bytes,error_message:null,
   started_at:startedAt,completed_at:completedAt,
   metadata:{source_intake_authorization_id:intakeAuthorizationId,source_registry_id:registryId,records_parsed:parsed.records.length,existing_records:existing.length,matched_records:reconciliation.matches.length,
    updated_records:updated,verified_open:verifiedOpen,verified_not_open:verifiedNotOpen,unmatched_records:reconciliation.unmatched,
    title_mismatches:reconciliation.titleMismatches,eligibility_verified:false}
  });
  if(logError)throw new Error("Records were reconciled but run audit logging failed: "+(logError?.message??String(logError)));
  return json({ok:true,mode:"official_dataset_reconciliation",dry_run:false,http_status:dataset.status,rows_parsed:parsed.records.length,
   existing_records:existing.length,matched_records:reconciliation.matches.length,updated_records:updated,
   verified_open:verifiedOpen,verified_not_open:verifiedNotOpen,unmatched_records:reconciliation.unmatched,
   title_mismatches:reconciliation.titleMismatches,
   note:"Only existing opportunities with matching CanadaBuys reference and title were updated. Source verification does not verify bidder eligibility or authorize bid submission."});
 }catch(error){
  const message=String((error as Error)?.message||error).slice(0,800);
  try{await db.from("velora_source_connector_runs").insert({organization_id:ORG_ID,source_id:SOURCE_ID,run_kind:"csv_reconcile",
   integration_method:"csv",outcome:"error",http_status:null,content_type:null,probe_bytes:null,error_message:message,
   started_at:startedAt,completed_at:new Date().toISOString(),metadata:{eligibility_verified:false}});}catch(_){/* preserve original */}
  return json({ok:false,error:message,note:"No submission, outreach, payment or bid was made."},500);
 }
})};
