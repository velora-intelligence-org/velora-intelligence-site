import { withSupabase } from "npm:@supabase/server@1";
import { captureRunLedgerFailure } from "../velora-scheduled-ted-discovery/run-ledger.ts";
import { sha256ResponsePages, signSourceRunManifest, sourceRunManifestFields } from "../_shared/source-run-attestation.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const API_BASE = "https://search.worldbank.org/api/v2/procnotices";
const SOURCE = "World Bank Group Procurement Notice dataset";
const SOURCE_URL = API_BASE;
const ADAPTER_VERSION = "worldbank-procnotices-v1";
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
  const triggerType=body?.trigger_type==="manual_authenticated"?"manual":"scheduled";
  const {data:permission,error:permissionError}=await db.from("sector_source_registry")
   .select("id,enabled,rights_status,health_status,adapter_version")
   .eq("organization_id",ORG_ID).eq("source_name",SOURCE).eq("source_url",SOURCE_URL).maybeSingle();
  if(permissionError)return Response.json({ok:false,error:"Source permission preflight failed; no publisher request made."},{status:503});
  if(permission?.enabled!==true||permission?.rights_status!=="open_data"||permission?.adapter_version!==ADAPTER_VERSION||!["healthy","degraded"].includes(permission.health_status))
   return Response.json({ok:true,skipped:true,reason:"World Bank source is not enabled, rights-approved and healthy; no publisher request made."},{status:409});
  const runKey=crypto.randomUUID();
  const started=new Date().toISOString();
  let runId:string|null=null;
  try {
   const {data:run,error:runError}=await db.from("sector_source_runs").insert({
    organization_id:ORG_ID,source_registry_id:permission.id,source_name:SOURCE,importer_key:"worldbank",
    trigger_type:triggerType,status:"running",idempotency_key:runKey,
    attempt_number:1,started_at:started,created_by:null
   }).select("id").single();
   if(runError)throw runError;
   runId=run.id;

   const headers={"Accept":"application/json","User-Agent":"VeloraScheduledDiscovery/1.0"};
   // Avoid a separate count probe: the publisher API's paginated response is the authoritative data request.
   const pageSize=200;
   let datasetCount: number | null = null;
   const pagesToFetch=1;
   const skip=0;
   const records:Record<string,unknown>[]=[];
   const rawResponsePages:Uint8Array[]=[];
   const fetchedAtMs=Date.now();
   let responseHttpStatus=200;
   for(let page=0;page<pagesToFetch;page++) {
    const pageSkip=skip+page*pageSize;
    const response=await fetch(API_BASE+"?format=json&rows="+pageSize+"&os="+pageSkip+"&srt=noticedate&order=desc",{
     headers,signal:AbortSignal.timeout(45000)
    });
    responseHttpStatus=response.status;
    const rawBytes=new Uint8Array(await response.arrayBuffer());
    if(!response.ok)throw new Error("World Bank API page "+(page+1)+" HTTP "+response.status+": "+new TextDecoder().decode(rawBytes).slice(0,500));
    rawResponsePages.push(rawBytes);
    const raw=new TextDecoder().decode(rawBytes);
    const payload=JSON.parse(raw);
    const totalValue=Number(payload.total);
    datasetCount=Number.isFinite(totalValue)&&totalValue>=0?totalValue:null;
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
   const seenNoticeIds = new Set<string>();
   for(const n of records) {
    const noticeType=str(n.notice_type);
    if(/contract\s*award/i.test(noticeType))continue;
    const title=str(pick(n,["bid_description","description","project_name","title"])).trim();
    const id=str(pick(n,["id","notice_id","procurement_notice_id"])).trim();
    const sourceUrl=canonical(pick(n,["url","notice_url","link"])) || (/^OP\d+$/i.test(id) ? "https://projects.worldbank.org/en/projects-operations/procurement-detail/"+encodeURIComponent(id) : null);
    if(!title||!id||!sourceUrl||seenNoticeIds.has(id))continue;
    seenNoticeIds.add(id);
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
   // Registry permission is administrator-controlled; successful imports do not re-enable or rewrite it.
   let inserted=0;
   for(let i=0;i<rows.length;i+=50) {
    const {data,error}=await db.from("sector_opportunities")
     .upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true})
     .select("id");
    if(error)throw error;
    inserted+=data?.length??0;
   }
   // Only official World Bank project URLs are eligible for provenance marking.
   // Other HTTPS links may remain stored as source links, but are not asserted as
   // World Bank-hosted notice URLs.
   const verificationNotices = rows
    .filter((row:any) => String(row.source_url).startsWith("https://projects.worldbank.org/"))
    .map((row:any) => ({
     id: String(row.source_record_id),
     title: String(row.title),
     source_url: String(row.source_url)
    }));


   // The exact raw response digest is signed with this run's identity and outcome.
   if(rawResponsePages.length===0)throw new Error("World Bank raw publisher response pages are missing.");
   const evidenceDigest = await sha256ResponsePages(rawResponsePages);

   // Provenance and run success commit in one database transaction.
   if(!runId)throw new Error("World Bank run ID is missing at finalization.");
   const keyId=Deno.env.get("VELORA_SOURCE_ATTESTATION_KEY_ID");
   const keyHex=Deno.env.get("VELORA_SOURCE_ATTESTATION_KEY_HEX");
   if(!keyId||!keyHex)throw new Error("World Bank source-run attestation key is not configured; run remains unfinalized.");
   const completedAtMs=Date.now();
   const manifest={
    protocolVersion:"1" as const,keyId,organizationId:ORG_ID,
    sourceRegistryId:permission.id,runId,importerKey:"worldbank",
    sourceName:SOURCE,officialEndpoint:SOURCE_URL,adapterVersion:ADAPTER_VERSION,
    responseSha256:evidenceDigest,fetchedAtMs,completedAtMs,httpStatus:responseHttpStatus,
    fetchedCount:records.length,parsedCount:records.length,candidateCount:rows.length,
    insertedCount:inserted,duplicateCount:Math.max(0,rows.length-inserted),
    rejectedCount:Math.max(0,records.length-rows.length),errorCount:0,
    nonce:crypto.randomUUID().replaceAll("-","")
   };
   const attestationFields=sourceRunManifestFields(manifest);
   const attestationSignature=await signSourceRunManifest(manifest,keyHex);
   const {data:finalized,error:finalizationError}=await db.rpc("finalize_worldbank_import_run_attested",{ 
    p_fields:attestationFields,p_signature_hex:attestationSignature,
    p_run_id:runId,
    p_notices:verificationNotices,
    p_fetched_count:records.length,
    p_candidate_count:rows.length,
    p_inserted_count:inserted,
    p_duplicate_count:Math.max(0,rows.length-inserted),
    p_rejected_count:Math.max(0,records.length-rows.length),
    p_result_summary:{finalization_confirmed:true,page_size:pageSize,pages_fetched:Math.ceil(records.length/pageSize),window_records:records.length,dataset_count:datasetCount,offset:skip,latest_window:true,contract_awards_excluded:true,non_award_candidates:rows.length}
   });
   if(finalizationError)throw finalizationError;
   if(!finalized)throw new Error("World Bank atomic finalizer returned no result.");
   const sourceVerifiedCount=Number(finalized.source_verified_count??0);
   
   return Response.json({
    ok:true,importer:"World Bank",run_id:runId,records_returned:records.length,
    valid_records:rows.length,inserted,duplicates_or_existing:Math.max(0,rows.length-inserted),
    total_dataset_records:datasetCount,offset:skip,window_records:records.length,pages_fetched:Math.ceil(records.length/pageSize),source_verified_count:sourceVerifiedCount??0,
    note:"Latest official World Bank procurement notices imported; source IDs, titles and canonical URLs are compared with the publisher API response. Contract awards excluded. Notices with past deadlines are marked expired; current status and bidder eligibility must still be checked against each original notice."
   });
  } catch(e) {
   const message=e instanceof Error?e.message:"World Bank scheduled import failed.";
   let runLedgerFailure:string|null=null;
   if(runId)runLedgerFailure=await captureRunLedgerFailure(()=>
    db.from("sector_source_runs").update({
     status:"failed",error_count:1,error_summary:message.slice(0,1000),
     completed_at:new Date().toISOString(),
     next_retry_at:new Date(Date.now()+15*60*1000).toISOString()
    }).eq("id",runId).eq("status","running").select("id").maybeSingle()
   );
   // Preserve the source registry state on importer errors; do not auto-disable it here.
   return Response.json({ok:false,importer:"World Bank",run_id:runId,error:message,run_ledger_update_error:runLedgerFailure},{status:502});
  }
 })
};