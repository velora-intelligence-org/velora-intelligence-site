import { withSupabase } from "npm:@supabase/server@1";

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
  try {
   const {data:run,error:runError}=await db.from("sector_source_runs").insert({
    organization_id:ORG_ID,source_name:SOURCE,importer_key:"worldbank",
    trigger_type:"scheduled",status:"running",idempotency_key:runKey,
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
   const datasetCount=Number(probe.total);
   if(!Number.isFinite(datasetCount)||datasetCount<1)throw new Error("World Bank API returned an invalid dataset count.");
   const pageSize=200;
   const pagesToFetch=1;
   const skip=0;
   const records:Record<string,unknown>[]=[];
   for(let page=0;page<pagesToFetch;page++) {
    const pageSkip=skip+page*pageSize;
    const response=await fetch(API_BASE+"?format=json&rows="+pageSize+"&os="+pageSkip+"&srt=noticedate&order=desc",{
     headers,signal:AbortSignal.timeout(45000)
    });
    const raw=await response.text();
    if(!response.ok)throw new Error("World Bank API page "+(page+1)+" HTTP "+response.status+": "+raw.slice(0,500));
    const payload=JSON.parse(raw);
    const noticeRows=payload.procnotices;
    const pageRows:Record<string,unknown>[]=Array.isArray(noticeRows)?noticeRows:noticeRows&&typeof noticeRows==="object"?Object.values(noticeRows) as Record<string,unknown>[]:Array.isArray(payload.data)?payload.data:Array.isArray(payload)?payload:[];
    if(!pageRows.length)break;
    records.push(...pageRows);
    if(pageRows.length<pageSize)break;
   }
   if(!records.length)throw new Error("World Bank API latest-page window returned no records.");
   if(!Array.isArray(records))throw new Error("World Bank API returned an unrecognised data shape.");
   const now=new Date().toISOString();
   const rows=[];
   for(const n of records) {
    const noticeType=str(n.notice_type);
    if(/contract\s*award/i.test(noticeType))continue;
    const title=str(pick(n,["bid_description","description","project_name","title"])).trim();
    const id=str(pick(n,["id","notice_id","procurement_notice_id"])).trim();
    const sourceUrl=canonical(pick(n,["url","notice_url","link"])) || (/^OP\d+$/i.test(id) ? "https://projects.worldbank.org/en/projects-operations/procurement-detail/"+encodeURIComponent(id) : null);
    if(!title||!id||!sourceUrl)continue;
    const deadline=dateIso(pick(n,["submission_deadline_date","deadline_date","submission_deadline","bid_deadline"]));
    const published=dateIso(pick(n,["noticedate","publication_date","published_date","notice_date"]));
    const countryField=["project_ctry_name","country_name","country"].find((key)=>n[key]!==undefined&&n[key]!==null&&n[key]!=="")||null;
    const countryRaw=countryField?n[countryField]:null;
    const country=str(countryRaw)||null;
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
     title:title.slice(0,240),buyer_or_counterparty:buyer,country:null,
     source_country_raw:countryRaw==null?null:typeof countryRaw === "string" ? countryRaw : JSON.stringify(countryRaw),
     source_country_field:countryField,
     opportunity_location_name:country,
     opportunity_geography_scope:"unknown",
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
   const {error:sourceError}=await db.from("sector_source_registry").upsert({
    organization_id:ORG_ID,created_by:null,sector:"public_sector",
    source_name:SOURCE,source_type:"official_api",source_url:SOURCE_URL,
    access_mode:"public_no_key",terms_url:TERMS_URL,enabled:true,
    health_status:"healthy",last_checked_at:now,last_success_at:now,last_error:null,
    notes:"System-initiated hourly import queries the newest 200 records from the public World Bank Procurement Notices API using rows/os pagination. Contract awards are excluded from bid-opportunity records; expired notices are retained as expired. Original notice status, deadline and bidder eligibility still require verification. Source dataset is public and attributed to the World Bank; hourly refresh uses a small page."
   },{onConflict:"organization_id,source_name,source_url"});
   if(sourceError)throw sourceError;
   let inserted=0;
   for(let i=0;i<rows.length;i+=50) {
    const {data,error}=await db.from("sector_opportunities")
     .upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true})
     .select("id");
    if(error)throw error;
    inserted+=data?.length??0;
   }
   const noticeIds = rows.map((row:any) => String(row.source_record_id)).filter(Boolean);
   const { data: sourceVerifiedCount, error: verifyError } = await db.rpc("mark_worldbank_source_verified", {
    p_notice_ids: noticeIds,
    p_verified_at: now
   });
   if(verifyError)throw verifyError;

   if(runId) {
    const {error}=await db.from("sector_source_runs").update({
     status:"succeeded",fetched_count:records.length,candidate_count:rows.length,
     inserted_count:inserted,duplicate_count:Math.max(0,rows.length-inserted),
     rejected_count:Math.max(0,records.length-rows.length),completed_at:new Date().toISOString(),
     result_summary:{page_size:pageSize,pages_fetched:Math.ceil(records.length/pageSize),window_records:records.length,dataset_count:datasetCount,offset:skip,latest_window:true,contract_awards_excluded:true,non_award_candidates:rows.length,source_verified_count:sourceVerifiedCount??0}
    }).eq("id",runId);
    if(error)throw error;
   }
   return Response.json({
    ok:true,importer:"World Bank",run_id:runId,records_returned:records.length,
    valid_records:rows.length,inserted,duplicates_or_existing:Math.max(0,rows.length-inserted),
    total_dataset_records:datasetCount,offset:skip,window_records:records.length,pages_fetched:Math.ceil(records.length/pageSize),source_verified_count:sourceVerifiedCount??0,
    note:"Latest official World Bank procurement notices imported and source IDs/titles verified against the publisher API. Contract awards excluded. Notices with past deadlines are marked expired; current status and bidder eligibility must still be checked against each original notice."
   });
  } catch(e) {
   const message=e instanceof Error?e.message:"World Bank scheduled import failed.";
   if(runId)await db.from("sector_source_runs").update({
    status:"failed",error_count:1,error_summary:message.slice(0,1000),
    completed_at:new Date().toISOString(),
    next_retry_at:new Date(Date.now()+15*60*1000).toISOString()
   }).eq("id",runId);
   await db.from("sector_source_registry").upsert({
    organization_id:ORG_ID,created_by:null,sector:"public_sector",
    source_name:SOURCE,source_type:"official_api",source_url:SOURCE_URL,
    access_mode:"public_no_key",terms_url:TERMS_URL,enabled:false,
    health_status:"degraded",last_checked_at:new Date().toISOString(),last_error:message.slice(0,1000)
   },{onConflict:"organization_id,source_name,source_url"});
   return Response.json({ok:false,importer:"World Bank",run_id:runId,error:message},{status:502});
  }
 })
};