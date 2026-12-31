import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";




const cors = {
  "Access-Control-Allow-Origin": "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin"
};
const API = "https://datacatalogapi.worldbank.org/dexapps/fone/api/apiservice?datasetId=DS00979&resourceId=RS00909&top=1000&type=json";
const SOURCE = "World Bank Group Procurement Notice dataset";
const TERMS = "https://datacatalogapi.worldbank.org/dexapps/fone/api/api-explorer?id=DS00979";
const sectors: [string,string[]][] = [
 ["real_estate",["real estate","property","housing","building","land development"]],
 ["aviation",["aviation","airport","aircraft","aerospace"]],
 ["energy",["energy","oil","gas","power","electricity","solar","renewable","grid","pipeline"]],
 ["construction",["construction","infrastructure","road","bridge","civil works"]],
 ["technology",["software","artificial intelligence","cybersecurity","data center","digital","information technology","cloud","ict"]],
 ["finance",["banking","finance","insurance","fintech","payment"]],
 ["agriculture",["agriculture","farm","food processing","irrigation","livestock"]],
 ["healthcare",["healthcare","hospital","medical","pharmaceutical","clinic","diagnostic"]],
 ["transport",["transport","logistics","fleet","railway","rail","truck","freight"]],
 ["maritime",["maritime","port","shipping","vessel","shipyard","harbour","harbor"]],
 ["manufacturing",["manufacturing","factory","industrial plant","production line"]],
 ["mining",["mining","minerals","quarry","geological","ore"]],
 ["telecoms",["telecommunications","telecom","broadband","fiber optic","fibre optic","mobile network","5g"]],
 ["education",["education","school","university","training","vocational","research"]],
 ["professional_services",["consulting","feasibility study","technical assistance","advisory","professional services"]],
 ["hospitality",["hotel","hospitality","tourism","resort","travel"]],
 ["public_sector",["government","municipal","public sector","ministry","public works"]]
];
function str(v: unknown): string {
 if(v==null)return "";
 if(typeof v==="string"||typeof v==="number")return String(v);
 if(Array.isArray(v))return v.map(str).filter(Boolean).join("; ");
 if(typeof v==="object")return Object.values(v as Record<string,unknown>).map(str).filter(Boolean).join("; ");
 return "";
}
function dateIso(v: unknown): string|null {
 const s=str(v).trim(); if(!s)return null;
 const d=new Date(s); return Number.isNaN(d.getTime())?null:d.toISOString();
}
function classify(v:string) {
 const t=v.toLowerCase(); let best={sector:"public_sector",hits:[] as string[]};
 for(const [sector,words] of sectors){const hits=words.filter(w=>t.includes(w));if(hits.length>best.hits.length)best={sector,hits};}
 return best;
}
function canonical(v:unknown) {
 try {const u=new URL(str(v));if(u.protocol!=="https:")return null;u.hash="";return u.toString();}catch{return null;}
}

Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return Response.json({error:"POST required."},{status:405,headers:cors});
 const auth=req.headers.get("Authorization");
 if(!auth?.startsWith("Bearer "))return Response.json({error:"A signed-in Velora session is required."},{status:401,headers:cors});
 const url=Deno.env.get("SUPABASE_URL"),key=_publishable??Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
 if(!url||!key)return Response.json({error:"Supabase public environment configuration is missing."},{status:500,headers:cors});
 const db=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:auth}}});
 let registryDb:any=null;let sourceRunId:string|null=null;const runKey=crypto.randomUUID();let fetchedCount=0,candidateCount=0,insertedCount=0,rejectedCount=0;
 try{
  const {data:userData,error:userError}=await db.auth.getUser(auth.slice(7));
  if(userError||!userData.user)return Response.json({error:"Session could not be authenticated."},{status:401,headers:cors});
  const {data:members,error:memberError}=await db.from("organization_members").select("organization_id,organizations(name)").eq("user_id",userData.user.id).order("created_at",{ascending:true});
  if(memberError)throw memberError;if(!members?.length)return Response.json({error:"No organisation membership found."},{status:403,headers:cors});
  const membership=members.find((m:any)=>String(m.organizations?.name??"").trim()==="VELORA INTELLIGENCE")??members[0];
  const serviceRoleKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!serviceRoleKey)return Response.json({error:"Trusted source-registry writer is unavailable."},{status:503,headers:cors});
  registryDb=createClient(url,serviceRoleKey,{auth:{persistSession:false,autoRefreshToken:false}});
  const sourceRegistryId=await assertScheduledSourceAllowed(registryDb,membership.organization_id,SOURCE,API,
    ["id","url","notice_type","publication_date","project_id","project_name","bid_description","procurement_category","procurement_method","deadline_date","country_code","country_name","region","sector"]);
  const {data:sourceRun,error:sourceRunError}=await registryDb.from("sector_source_runs").insert({
   organization_id:membership.organization_id,source_registry_id:sourceRegistryId,source_name:SOURCE,
   importer_key:"world_bank_manual_import",trigger_type:"manual",status:"running",
   idempotency_key:runKey,lease_token:runKey,heartbeat_at:new Date().toISOString(),attempt_number:1,started_at:new Date().toISOString(),created_by:userData.user.id
  }).select("id").single();
  if(sourceRunError)throw sourceRunError;sourceRunId=sourceRun.id;
  const response=await fetch(API,{headers:{"Accept":"application/json","User-Agent":"VeloraOpportunityImporter/1.0 (+https://odorhenry002.github.io/veloria-intelligence-site/)"},signal:AbortSignal.timeout(45000)});
  const raw=await response.text();if(!response.ok)throw new Error("World Bank API HTTP "+response.status+": "+raw.slice(0,500));
  const {data:fetchHeartbeatOk,error:fetchHeartbeatError}=await registryDb.rpc("velora_heartbeat_source_run",{p_run_id:sourceRunId,p_lease_token:runKey});if(fetchHeartbeatError||fetchHeartbeatOk!==true)throw new Error("World Bank importer lost its source-run lease after API retrieval.");
  const payload=JSON.parse(raw);const records=Array.isArray(payload.data)?payload.data:Array.isArray(payload)?payload:[];fetchedCount=records.length;
  if(!Array.isArray(records))throw new Error("World Bank API returned an unrecognised data shape.");
  const now=new Date().toISOString();const rows=[];
  for(const n of records){
   const title=str(n.bid_description||n.description||n.title).trim();const id=str(n.id).trim();const sourceUrl=canonical(n.url);
   if(!title||!id||!sourceUrl){rejectedCount++;continue;}
   const deadline=dateIso(n.deadline_date);const published=dateIso(n.publication_date);
   const country=str(n.country_name)||null;const project=str(n.project_id)||null;
   const buyer=str(n.implementing_agency||n.buyer_name)||null;
   const evidence=[
    "World Bank notice ID: "+id,"Bid description: "+title,
    country?"Country: "+country:null,project?"Project ID: "+project:null,
    str(n.notice_type)?"Notice type: "+str(n.notice_type):null,
    str(n.procurement_category)?"Procurement category: "+str(n.procurement_category):null,
    str(n.procurement_method)?"Procurement method: "+str(n.procurement_method):null,
    published?"Publication date: "+published:null,deadline?"Deadline: "+deadline:null,
    str(n.sector)?"Sector: "+str(n.sector):null
   ].filter(Boolean).join(" | ").slice(0,2800);
   const c=classify([title,country,project,str(n.procurement_category),str(n.sector)].join(" "));
   rows.push({
    organization_id:membership.organization_id,created_by:userData.user.id,sector:c.sector,
    opportunity_type:"World Bank-financed procurement notice",title:title.slice(0,240),
    buyer_or_counterparty:buyer,country,description:evidence,published_at:published,deadline_at:deadline,
    source_name:SOURCE,source_url:sourceUrl,evidence_excerpt:evidence,evidence_captured_at:now,
    source_record_id:id, status:"new",eligibility_status:"unknown",match_score:0,
    match_explanation:{method:"World Bank official procurement dataset; keyword-based sector classification",sector_keyword_hits:c.hits,project_id:project,notice_type:str(n.notice_type),procurement_category:str(n.procurement_category),procurement_method:str(n.procurement_method),eligibility_verified:false,review_required:true},
    duplicate_key:"WB:"+id,source_verified:false,
    next_action:"Open the full notice and confirm it is still open, place of performance, Nigerian bidder eligibility, local registration, financial/technical capacity, consortium rules and submission deadline."
   });
  }
  candidateCount=rows.length;
  let saved=0;
  for(let i=0;i<rows.length;i+=50){
   const {data:heartbeatOk,error:heartbeatError}=await registryDb.rpc("velora_heartbeat_source_run",{p_run_id:sourceRunId,p_lease_token:runKey});if(heartbeatError||heartbeatOk!==true)throw new Error("World Bank importer lost its source-run lease before an opportunity batch.");
   const {data,error}=await db.from("sector_opportunities").upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");
   if(error)throw error;saved+=(data||[]).length;insertedCount=saved;
  }
  const {data:finalized,error:runUpdateError}=await registryDb.rpc("velora_finalize_source_run",{p_run_id:sourceRunId,p_lease_token:runKey,p_status:"succeeded",p_fetched_count:records.length,p_candidate_count:rows.length,p_inserted_count:saved,p_duplicate_count:Math.max(0,rows.length-saved),p_rejected_count:rejectedCount+Math.max(0,records.length-rows.length),p_error_count:0,p_error_summary:null,p_next_retry_at:null,p_result_summary:{total_dataset_records:payload.count??null,batch_limit:1000}});if(runUpdateError)throw runUpdateError;if(finalized!==true)throw new Error("World Bank importer lost ownership before finalization.");
  return Response.json({ok:true,source:SOURCE,records_returned:records.length,valid_records:rows.length,new_records_saved:saved,duplicates_or_existing:Math.max(0,rows.length-saved),total_dataset_records:payload.count??null,batch_limit:1000,note:"Dataset includes historical procurement notices. Verify open status, deadline, full notice and Nigerian bidder eligibility before pursuing."},{headers:cors});
 }catch(e){
  const message=e instanceof Error?e.message:"World Bank import failed.";
  let finalizationError:string|null=null;
  if(sourceRunId&&registryDb){
   const {data:finalized,error:finalizeError}=await registryDb.rpc("velora_finalize_source_run",{
    p_run_id:sourceRunId,p_lease_token:runKey,p_status:"failed",
    p_fetched_count:fetchedCount,p_candidate_count:candidateCount,p_inserted_count:insertedCount,
    p_duplicate_count:Math.max(0,candidateCount-insertedCount),p_rejected_count:rejectedCount,
    p_error_count:1,p_error_summary:message.slice(0,1000),p_next_retry_at:null,
    p_result_summary:{partial:true,fetched_count:fetchedCount,candidate_count:candidateCount,inserted_count:insertedCount,rejected_count:rejectedCount}
   });
   if(finalizeError)finalizationError=finalizeError.message;
   else if(finalized!==true)finalizationError="Source-run failure finalization did not confirm lease ownership.";
   if(finalizationError)console.error("World Bank source-run failure finalization failed:",finalizationError);
  }
  return Response.json({error:message,finalization_error:finalizationError},{status:502,headers:cors});
 }
});