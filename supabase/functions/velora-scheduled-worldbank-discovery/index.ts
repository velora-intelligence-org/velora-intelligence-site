import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const API_BASE = "https://search.worldbank.org/api/v2/procnotices";
const SOURCE = "World Bank Group Procurement Notice dataset";
const SOURCE_URL = "https://projects.worldbank.org/en/projects-operations/procurement?srce=both";
const TERMS_URL = "https://financesone.worldbank.org/d/DS00979";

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
 if(typeof v==="object") {
  const o=v as Record<string,unknown>;
  return Object.entries(o).map(([language, localized]) => { const text = str(localized); return text ? language + ": " + text : ""; }).filter(Boolean).join("; ");
 }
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
function canonical(v:unknown): string|null {
 try {const u=new URL(str(v));if(u.protocol!=="https:")return null;u.hash="";return u.toString();}catch{return null;}
}
function pick(n:Record<string,unknown>, keys:string[]): unknown {
 for(const key of keys) if(n[key]!==undefined && n[key]!==null && n[key]!=="") return n[key];
 return null;
}

export default {
 fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
  if(req.method!=="POST")return Response.json({error:"POST required."},{status:405});
  const db=ctx.supabaseAdmin;
  const body=await req.json().catch(()=>({}));
  const runKey=crypto.randomUUID();
  const started=new Date().toISOString();
  let runId:string|null=null;
  const records:Record<string,unknown>[]=[];
  const rows:Record<string,unknown>[]=[];
  let fetchedCount=0,candidateCount=0,insertedCount=0,rejectedCount=0;
  try {
   const sourceRegistryId=await assertScheduledSourceAllowed(db,ORG_ID,SOURCE,SOURCE_URL,
    ["publication-number","notice-type","notice-title","buyer-name","buyer-country","publication-date","deadline-receipt-tender-date-lot","estimated-value-proc","estimated-value-cur-proc","classification-cpv"]);
   const {data:run,error:runError}=await db.from("sector_source_runs").insert({
    organization_id:ORG_ID,source_registry_id:sourceRegistryId,source_name:SOURCE,importer_key:"worldbank",
    trigger_type:"scheduled",status:"running",idempotency_key:runKey,
    lease_token:runKey,heartbeat_at:started,
    attempt_number:1,started_at:started,created_by:null
   }).select("id").single();
   if(runError)throw runError;
   runId=run.id;

   const headers={"Accept":"application/json","User-Agent":"VeloraScheduledDiscovery/1.0"};
   const probeResponse=await fetch(API_BASE+"?format=json&rows=1&os=0&srt=noticedate&order=desc",{
    headers,signal:AbortSignal.timeout(30000)
   });
   const probeRaw=await probeResponse.text();
   if(!probeResponse.ok)throw new Error("World Bank API count request HTTP "+probeResponse.status+": "+probeRaw.slice(0,500));
   const probe=JSON.parse(probeRaw);
   const {data:probeHeartbeatOk,error:probeHeartbeatError}=await db.rpc("velora_heartbeat_source_run",{
    p_run_id:runId,p_lease_token:runKey
   });
   if(probeHeartbeatError)throw probeHeartbeatError;
   if(probeHeartbeatOk!==true)throw new Error("World Bank importer lost ownership after its dataset-count request.");
   const datasetCount=Number(probe.total);
   if(!Number.isFinite(datasetCount)||datasetCount<1)throw new Error("World Bank API returned an invalid dataset count.");
   const pageSize=200;
   const pagesToFetch=1;
   const skip=0;
   for(let page=0;page<pagesToFetch;page++) {
    const pageSkip=skip+page*pageSize;
    const response=await fetch(API_BASE+"?format=json&rows="+pageSize+"&os="+pageSkip+"&srt=noticedate&order=desc",{
     headers,signal:AbortSignal.timeout(45000)
    });
    const raw=await response.text();
    if(!response.ok)throw new Error("World Bank API page "+(page+1)+" HTTP "+response.status+": "+raw.slice(0,500));
    const payload=JSON.parse(raw);
    const {data:pageHeartbeatOk,error:pageHeartbeatError}=await db.rpc("velora_heartbeat_source_run",{
     p_run_id:runId,p_lease_token:runKey
    });
    if(pageHeartbeatError)throw pageHeartbeatError;
    if(pageHeartbeatOk!==true)throw new Error("World Bank importer lost ownership after fetching a notice page.");
    const noticeRows=payload.procnotices;
    const pageRows:Record<string,unknown>[]=Array.isArray(noticeRows)?noticeRows:noticeRows&&typeof noticeRows==="object"?Object.values(noticeRows) as Record<string,unknown>[]:Array.isArray(payload.data)?payload.data:Array.isArray(payload)?payload:[];
    if(!pageRows.length)break;
    records.push(...pageRows);
    fetchedCount=records.length;
    if(pageRows.length<pageSize)break;
   }
   if(!records.length)throw new Error("World Bank API latest-page window returned no records.");
   if(!Array.isArray(records))throw new Error("World Bank API returned an unrecognised data shape.");
   const now=new Date().toISOString();
   for(const n of records) {
    const noticeType=str(n.notice_type);
    if(/contract\s*award/i.test(noticeType))continue;
    const title=str(pick(n,["bid_description","description","project_name","title"])).trim();
    const id=str(pick(n,["id","notice_id","procurement_notice_id"])).trim();
    const sourceUrl=canonical(pick(n,["url","notice_url","link"])) || (/^OP\d+$/i.test(id) ? "https://projects.worldbank.org/en/projects-operations/procurement-detail/"+encodeURIComponent(id) : null);
    if(!title||!id||!sourceUrl)continue;
    const deadline=dateIso(pick(n,["submission_deadline_date","deadline_date","submission_deadline","bid_deadline"]));
    const published=dateIso(pick(n,["noticedate","publication_date","published_date","notice_date"]));
    const country=str(pick(n,["project_ctry_name","country_name","country"]))||null;
    const project=str(pick(n,["project_id","project_number"]))||null;
    const buyer=str(pick(n,["contact_organization","implementing_agency","buyer_name","agency"]))||null;
    const category=str(pick(n,["procurement_group","procurement_category","procurement_type"]));
    const method=str(pick(n,["procurement_method_name","procurement_method_code","procurement_method","method"]));
    const sourceSector=str(n.sector);
    const evidence=[
     "World Bank notice ID: "+id,"Bid description: "+title,
     country?"Country: "+country:null,project?"Project ID: "+project:null,
     noticeType?"Notice type: "+noticeType:null,
     category?"Procurement category: "+category:null,
     method?"Procurement method: "+method:null,
     published?"Publication date: "+published:null,
     deadline?"Deadline: "+deadline:null,
     sourceSector?"Sector: "+sourceSector:null,
      str(n.notice_status)?"Publisher status: "+str(n.notice_status):null,
     "Original notice URL: "+sourceUrl
    ].filter(Boolean).join(" | ").slice(0,2800);
    const c=classify([title,country,project,category,sourceSector].join(" "));
    rows.push({
     organization_id:ORG_ID,created_by:null,sector:c.sector,
     opportunity_type:"World Bank-financed procurement notice",
     title:title.slice(0,240),buyer_or_counterparty:buyer,country,
     description:evidence,published_at:published,deadline_at:deadline,
     source_name:SOURCE,source_url:sourceUrl,evidence_excerpt:evidence,evidence_captured_at:now,
     source_record_id:id,status:deadline && deadline < now ? "expired" : "new",eligibility_status:"unknown",match_score:0,
     match_explanation:{
      method:"World Bank public procurement dataset; deterministic keyword classification",
      sector_keyword_hits:c.hits,project_id:project,notice_type:noticeType,
      procurement_category:category,procurement_method:method,
      eligibility_verified:false,review_required:true
     },
     duplicate_key:"WB:"+id,source_verified:false,
     next_action:"Open the original notice and verify it is still open, deadline, place of performance, eligibility for the bidder's country of registration, local registration, capacity and consortium requirements."
    });
   }
   candidateCount=rows.length;
   rejectedCount=Math.max(0,records.length-rows.length);
   let inserted=0;
   for(let i=0;i<rows.length;i+=50) {
    const {data:heartbeatOk,error:heartbeatError}=await db.rpc("velora_heartbeat_source_run",{
     p_run_id:runId,p_lease_token:runKey
    });
    if(heartbeatError)throw heartbeatError;
    if(heartbeatOk!==true)throw new Error("World Bank importer lost ownership before writing an opportunity batch.");
    const {data,error}=await db.from("sector_opportunities")
     .upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true})
     .select("id");
    if(error)throw error;
    inserted+=data?.length??0;
    insertedCount=inserted;
   }
   const {data:verifyHeartbeatOk,error:verifyHeartbeatError}=await db.rpc("velora_heartbeat_source_run",{
    p_run_id:runId,p_lease_token:runKey
   });
   if(verifyHeartbeatError)throw verifyHeartbeatError;
   if(verifyHeartbeatOk!==true)throw new Error("World Bank importer lost ownership before source verification.");
   const noticeIds = rows.map((row:any) => String(row.source_record_id)).filter(Boolean);
   const { data: sourceVerifiedCount, error: verifyError } = await db.rpc("mark_worldbank_source_verified", {
    p_notice_ids: noticeIds,
    p_verified_at: now
   });
   if(verifyError)throw verifyError;

   const {data:finalized,error:finalizeError}=await db.rpc("velora_finalize_source_run",{
    p_run_id:runId,p_lease_token:runKey,p_status:"succeeded",
    p_fetched_count:records.length,p_candidate_count:rows.length,p_inserted_count:inserted,
    p_duplicate_count:Math.max(0,rows.length-inserted),p_rejected_count:Math.max(0,records.length-rows.length),
    p_error_count:0,p_error_summary:null,p_next_retry_at:null,
    p_result_summary:{page_size:pageSize,pages_fetched:Math.ceil(records.length/pageSize),window_records:records.length,dataset_count:datasetCount,offset:skip,latest_window:true,contract_awards_excluded:true,non_award_candidates:rows.length,source_verified_count:sourceVerifiedCount??0}
   });
   if(finalizeError)throw finalizeError;
   if(finalized!==true)throw new Error("World Bank importer lost ownership before finalization.");
   return Response.json({
    ok:true,importer:"World Bank",run_id:runId,records_returned:records.length,
    valid_records:rows.length,inserted,duplicates_or_existing:Math.max(0,rows.length-inserted),
    total_dataset_records:datasetCount,offset:skip,window_records:records.length,pages_fetched:Math.ceil(records.length/pageSize),source_verified_count:sourceVerifiedCount??0,
    note:"Latest official World Bank procurement notices imported and source IDs/titles verified against the publisher API. Contract awards excluded. Notices with past deadlines are marked expired; current status and bidder eligibility must still be checked against each original notice."
   });
  } catch(e) {
   const message=e instanceof Error?e.message:"World Bank scheduled import failed.";
   let finalizationError:string|null=null;
   if(runId){
    const {data:finalized,error:finalizeError}=await db.rpc("velora_finalize_source_run",{
     p_run_id:runId,p_lease_token:runKey,p_status:"failed",
     p_fetched_count:fetchedCount,p_candidate_count:candidateCount,p_inserted_count:insertedCount,
     p_duplicate_count:Math.max(0,candidateCount-insertedCount),p_rejected_count:rejectedCount,
     p_error_count:1,p_error_summary:message.slice(0,1000),
     p_next_retry_at:new Date(Date.now()+15*60*1000).toISOString(),
     p_result_summary:{partial:true,fetched_count:fetchedCount,candidate_count:candidateCount,inserted_count:insertedCount,rejected_count:rejectedCount}
    });
    if(finalizeError)finalizationError=finalizeError.message;
    else if(finalized!==true)finalizationError="Source-run failure finalization did not confirm lease ownership.";
    if(finalizationError)console.error("World Bank source-run failure finalization failed:",finalizationError);
   }
   return Response.json({ok:false,importer:"World Bank",run_id:runId,error:message,finalization_error:finalizationError},{status:502});
  }
 })
};