import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";


const cors={"Access-Control-Allow-Origin":"https://odorhenry002.github.io","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS","Vary":"Origin"};
const API="https://api.ted.europa.eu/v3/notices/search";
const SOURCE="TED Europe public procurement Search API";
const TERMS="https://docs.ted.europa.eu/api/latest/search.html";
const fields=["publication-number","notice-type","notice-title","buyer-name","buyer-country","publication-date","deadline-receipt-tender-date-lot","estimated-value-proc","estimated-value-cur-proc","classification-cpv"];
const sectors: [string,string[]][]=[
["real_estate",["real estate","property","housing","building","land development"]],
["aviation",["aviation","airport","aircraft","aerospace","air navigation"]],
["energy",["energy","oil","gas","power","electricity","solar","renewable","grid","pipeline"]],
["construction",["construction","infrastructure","road","bridge","civil works"]],
["technology",["software","artificial intelligence","cybersecurity","data center","digital","information technology","cloud"]],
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
function textFor(v: unknown): string {
 if(v==null)return "";
 if(typeof v==="string")return v;
 if(Array.isArray(v))return v.map(textFor).filter(Boolean).join("; ");
 if(typeof v==="object"){
  const obj=v as Record<string,unknown>;
  for(const k of ["eng","en","und"])if(obj[k])return textFor(obj[k]);
  return Object.values(obj).map(textFor).filter(Boolean).join("; ");
 }
 return String(v);
}
function list(v: unknown): string[] {
 return Array.isArray(v)?v.map(textFor).filter(Boolean):v==null?[]:[textFor(v)].filter(Boolean);
}
function classify(s: string): {sector:string;hits:string[]} {
 const t=s.toLowerCase();let best:{sector:string;hits:string[]}={sector:"public_sector",hits:[]};
 for(const [sector,words] of sectors){const hits=words.filter(w=>t.includes(w));if(hits.length>best.hits.length)best={sector,hits};}
 return best;
}
function dateIso(v: unknown): string|null {
 if(!v)return null;let s=String(v).trim();
 if(/^\d{4}-\d{2}-\d{2}[+-]\d{2}:\d{2}$/.test(s))s=s.replace(/([+-]\d{2}:\d{2})$/,"T00:00:00$1");
 const d=new Date(s);return Number.isNaN(d.getTime())?null:d.toISOString();
}
function noticeLink(n: Record<string,unknown>): string|null {
 const links=(n.links as Record<string,unknown>)||{};
 const html=links.html||links.HTML||links;
 const candidate=textFor(html);
 if(/^https:\/\//i.test(candidate))return candidate;
 const id=encodeURIComponent(String(n["publication-number"]||""));
 return id?"https://ted.europa.eu/en/notice/-/detail/"+id:null;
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
    ["notice_id","publication_number","title","description","publication_date","deadline","buyer","country","place_of_performance","cpv","notice_type","url"]);
  const {data:sourceRun,error:sourceRunError}=await registryDb.from("sector_source_runs").insert({
   organization_id:membership.organization_id,source_registry_id:sourceRegistryId,source_name:SOURCE,
   importer_key:"ted_manual_import",trigger_type:"manual",status:"running",
   idempotency_key:runKey,lease_token:runKey,heartbeat_at:new Date().toISOString(),attempt_number:1,started_at:new Date().toISOString(),created_by:userData.user.id
  }).select("id").single();
  if(sourceRunError)throw sourceRunError;sourceRunId=sourceRun.id;
  const body=await req.json().catch(()=>({}));
  const days=Math.max(1,Math.min(90,Number(body.days)||30));
  const since=new Date(Date.now()-days*86400000).toISOString().slice(0,10).replace(/-/g,"");
  const query="publication-date>="+since+" AND notice-type=cn-standard SORT BY publication-date DESC";
  const response=await fetch(API,{method:"POST",headers:{"Content-Type":"application/json","Accept":"application/json","User-Agent":"VeloraOpportunityImporter/1.0 (+https://odorhenry002.github.io/veloria-intelligence-site/)"},body:JSON.stringify({query,fields,limit:100,page:1,scope:"ALL",checkQuerySyntax:false,paginationMode:"PAGE_NUMBER"}),signal:AbortSignal.timeout(45000)});
  const raw=await response.text();if(!response.ok)throw new Error("TED Search API HTTP "+response.status+": "+raw.slice(0,700));
  const {data:fetchHeartbeatOk,error:fetchHeartbeatError}=await registryDb.rpc("velora_heartbeat_source_run",{p_run_id:sourceRunId,p_lease_token:runKey});if(fetchHeartbeatError||fetchHeartbeatOk!==true)throw new Error("TED importer lost its source-run lease after API retrieval.");
  const payload=JSON.parse(raw);if(payload.timedOut)throw new Error("TED search timed out; retry with a shorter date window.");
  const notices=Array.isArray(payload.notices)?payload.notices:[];fetchedCount=notices.length;
  const now=new Date().toISOString();
  const rows=[];
  for(const n of notices){
   const pub=String(n["publication-number"]||"").trim();if(!pub){rejectedCount++;continue;}
   const title=textFor(n["notice-title"])||("TED notice "+pub);
   const buyer=textFor(n["buyer-name"])||null;
   const countries=list(n["buyer-country"]);
   const cpv=list(n["classification-cpv"]);
   const deadline=list(n["deadline-receipt-tender-date-lot"]);
   const earliestDeadline=deadline.map(dateIso).filter(Boolean).sort()[0]||null;
   const valueRaw=n["estimated-value-proc"];
   const value=valueRaw!=null&&valueRaw!==""&&Number.isFinite(Number(valueRaw))&&Number(valueRaw)>=0?Number(valueRaw):null;
   const currency=textFor(n["estimated-value-cur-proc"]).toUpperCase();
   const pubDate=textFor(n["publication-date"]);
   const sourceUrl=noticeLink(n);
   if(!sourceUrl)continue;
   const evidence=[ "Publication number: "+pub,"Notice title: "+title,buyer?"Buyer: "+buyer:null,countries.length?"Buyer country: "+countries.join(", "):null,"Publication date: "+pubDate,deadline.length?"Tender deadline(s): "+deadline.join(", "):null,cpv.length?"CPV classification: "+cpv.join(", "):null ].filter(Boolean).join(" | ").slice(0,2800);
   const classification=classify(title+" "+buyer+" "+cpv.join(" "));
   rows.push({
    organization_id:membership.organization_id,created_by:userData.user.id,sector:classification.sector,
    opportunity_type:"EU public procurement contract notice",title:title.slice(0,240),
    buyer_or_counterparty:buyer,country:countries[0]||null,description:evidence,
    published_at:dateIso(pubDate),deadline_at:earliestDeadline,source_name:SOURCE,source_url:sourceUrl,evidence_excerpt:evidence,
    evidence_captured_at:now,source_record_id:pub,estimated_value:value,
    currency:/^[A-Z]{3}$/.test(currency)?currency:null,status:"new",eligibility_status:"unknown",
    match_score:0,match_explanation:{method:"TED published notice import; deterministic title/buyer/CPV keyword classification",sector_keyword_hits:classification.hits,cpv_codes:cpv,buyer_countries:countries,eligibility_verified:false,review_required:true},
    duplicate_key:"TED:"+pub,source_verified:false,
    next_action:"Review full TED notice, place of performance, eligibility for a Nigerian bidder, consortium/subcontracting options, deadlines and required registrations."
   });
  }
  candidateCount=rows.length;
  let saved=0;
  for(let i=0;i<rows.length;i+=50){
   const {data:heartbeatOk,error:heartbeatError}=await registryDb.rpc("velora_heartbeat_source_run",{p_run_id:sourceRunId,p_lease_token:runKey});if(heartbeatError||heartbeatOk!==true)throw new Error("TED importer lost its source-run lease before an opportunity batch.");
   const {data,error}=await db.from("sector_opportunities").upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");
   if(error)throw error;saved+=(data||[]).length;insertedCount=saved;
  }
  const {data:finalized,error:runUpdateError}=await registryDb.rpc("velora_finalize_source_run",{p_run_id:sourceRunId,p_lease_token:runKey,p_status:"succeeded",p_fetched_count:notices.length,p_candidate_count:rows.length,p_inserted_count:saved,p_duplicate_count:Math.max(0,rows.length-saved),p_rejected_count:rejectedCount+Math.max(0,notices.length-rows.length),p_error_count:0,p_error_summary:null,p_next_retry_at:null,p_result_summary:{query,days_searched:days}});if(runUpdateError)throw runUpdateError;if(finalized!==true)throw new Error("TED importer lost ownership before finalization.");
  return Response.json({ok:true,source:SOURCE,query,days_searched:days,notices_returned:notices.length,valid_records:rows.length,new_records_saved:saved,duplicates_or_existing:Math.max(0,rows.length-saved),total_matching_notices:payload.totalNoticeCount??null,note:"TED notices are EU procurement notices, not proof that a Nigerian company is eligible. Check each notice, place of performance, procurement rules, funding and consortium/subcontracting terms. This run retrieves at most 100 notices; pagination is not yet automated."},{headers:cors});
 }catch(e){
  const message=e instanceof Error?e.message:"TED import failed.";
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
   if(finalizationError)console.error("TED source-run failure finalization failed:",finalizationError);
  }
  return Response.json({error:message,finalization_error:finalizationError},{status:502,headers:cors})
 }
});