import { withSupabase } from "npm:@supabase/server@1";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE = "FreeTender global public tenders JSON Feed";
const SOURCE_URL = "https://freetender.net/feed.json";
const TERMS_URL = "https://freetender.net/open-data";
const SECTORS: [string,string[]][] = [
 ["agriculture",["agriculture","farm","farming","livestock","irrigation","crop","food processing"]],
 ["aviation",["aviation","airport","aircraft","airline","aerospace"]],
 ["construction",["construction","infrastructure","road","bridge","building","civil works"]],
 ["education",["education","school","university","training","research","scholarship"]],
 ["energy",["energy","oil","gas","power","electricity","solar","renewable","pipeline","refinery"]],
 ["finance",["banking","finance","insurance","fintech","payment","financial"]],
 ["healthcare",["healthcare","hospital","medical","pharmaceutical","clinic","diagnostic"]],
 ["hospitality",["hotel","hospitality","tourism","resort","catering","travel"]],
 ["manufacturing",["manufacturing","factory","industrial plant","production line","machinery"]],
 ["maritime",["maritime","port","shipping","vessel","shipyard","harbour","harbor"]],
 ["mining",["mining","minerals","quarry","geological","ore"]],
 ["professional_services",["consulting","audit","legal services","feasibility study","technical assistance","advisory"]],
 ["real_estate",["real estate","property","housing","land development","commercial property"]],
 ["technology",["software","artificial intelligence","cybersecurity","data center","digital","information technology","cloud","ict"]],
 ["telecoms",["telecommunications","telecom","broadband","fiber optic","fibre optic","mobile network","5g"]],
 ["transport",["transport","logistics","fleet","railway","rail","truck","freight"]],
 ["public_sector",["government","municipal","public sector","ministry","public works"]]
];
function str(v: unknown): string {
 if(v==null)return "";
 if(typeof v==="string"||typeof v==="number")return String(v);
 if(Array.isArray(v))return v.map(str).filter(Boolean).join("; ");
 if(typeof v==="object")return Object.entries(v as Record<string,unknown>).map(([k,x])=>k+": "+str(x)).filter(x=>!x.endsWith(": ")).join("; ");
 return "";
}
function first(o:Record<string,unknown>, keys:string[]):unknown {
 for(const k of keys) if(o[k]!==undefined&&o[k]!==null&&o[k]!=="")return o[k];
 return null;
}
function url(v:unknown):string|null {
 try {const u=new URL(str(v));if(u.protocol!=="https:")return null;u.hash="";for(const k of [...u.searchParams.keys()])if(/^utm_|^fbclid$|^gclid$/i.test(k))u.searchParams.delete(k);return u.toString();}catch{return null;}
}
function date(v:unknown):string|null {const s=str(v).trim();if(!s)return null;const d=new Date(s);return Number.isNaN(d.getTime())?null:d.toISOString();}
function classify(s:string){const t=s.toLowerCase();let best={sector:"public_sector",hits:[] as string[]};for(const [sector,words] of SECTORS){const hits=words.filter(w=>t.includes(w));if(hits.length>best.hits.length)best={sector,hits};}return best;}

export default { fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req,ctx) => {
 if(req.method!=="POST")return Response.json({error:"POST required."},{status:405});
 const db=ctx.supabaseAdmin; const started=new Date().toISOString(); const runKey=crypto.randomUUID(); let runId:string|null=null;
 try {
  const {data:run,error:runErr}=await db.from("sector_source_runs").insert({
   organization_id:ORG_ID,source_name:SOURCE,importer_key:"freetender_json",
   trigger_type:"scheduled",status:"running",idempotency_key:runKey,attempt_number:1,started_at:started,created_by:null
  }).select("id").single();
  if(runErr)throw runErr;runId=run.id;
  const response=await fetch(SOURCE_URL,{headers:{Accept:"application/feed+json, application/json","User-Agent":"VeloraGlobalDiscovery/1.0 (+https://odorhenry002.github.io/velora-intelligence-site/)"},
   signal:AbortSignal.timeout(30000)});
  const raw=await response.text();if(!response.ok)throw new Error("FreeTender feed HTTP "+response.status+": "+raw.slice(0,400));
  const feed=JSON.parse(raw);
  if(!Array.isArray(feed.items))throw new Error("Feed response is not a JSON Feed with an items array.");
  const now=new Date().toISOString();const rows:any[]=[];let rejected=0;
  for(const item of feed.items.slice(0,200) as Record<string,unknown>[]) {
   const title=str(item.title).trim();const sourceUrl=url(first(item,["url","external_url"]));
   if(!title||!sourceUrl){rejected++;continue;}
   const content=str(first(item,["content_text","summary","content_html","description"]))||title;
   const excerpt=content.slice(0,5000);
   const id=str(first(item,["id","guid"]))||sourceUrl;
   const country=str(first(item,["country","country_name"]))||null;
   const buyer=str(first(item,["buyer","buyer_name","organisation","organization","publisher"]))||null;
   const deadline=date(first(item,["deadline","closing_date","date_closes","submission_deadline"]));
   const published=date(first(item,["date_published","published_at","publication_date"]));
   const tags=str(item.tags);
   const category=str(first(item,["sector","category","procurement_category"]))||tags;
   const c=classify([title,excerpt,category].join(" "));
   const evidence=["Feed record ID: "+id,country?"Country: "+country:null,buyer?"Buyer/publisher: "+buyer:null,
    category?"Category/tags: "+category:null,published?"Published: "+published:null,deadline?"Deadline: "+deadline:null,
    "Feed item URL: "+sourceUrl,"Feed: "+SOURCE_URL].filter(Boolean).join(" | ").slice(0,5000);
   rows.push({organization_id:ORG_ID,created_by:null,sector:c.sector,opportunity_type:"Public tender / RFP / EOI / funding call",
    title:title.slice(0,240),buyer_or_counterparty:buyer,country,description:excerpt,published_at:published,deadline_at:deadline,
    source_name:SOURCE,source_url:sourceUrl,evidence_excerpt:evidence,evidence_captured_at:now,source_record_id:id.slice(0,500),
    status:deadline&&deadline<now?"expired":"new",eligibility_status:"unknown",match_score:0,
    match_explanation:{method:"FreeTender JSON Feed; source-provided title/content/tags with deterministic keyword sector classification",
     sector_keyword_hits:c.hits,source_category:category||null,source_verified:false,eligibility_verified:false,
     attribution:"FreeTender; open dataset published under CC BY 4.0. Feed items require verification at the issuing authority."},
    duplicate_key:"FREETENDER:"+sourceUrl,source_verified:false,
    next_action:"Open the issuing authority's original notice; verify current status, deadline, buyer identity, country, eligibility, documents and submission channel before pursuing."});
  }
  const {error:sourceErr}=await db.from("sector_source_registry").upsert({organization_id:ORG_ID,created_by:null,
   sector:"public_sector",source_name:SOURCE,source_type:"public_feed",source_url:SOURCE_URL,access_mode:"public_no_key",
   terms_url:TERMS_URL,enabled:true,health_status:"healthy",last_checked_at:now,last_success_at:now,last_error:null,
   notes:"Scheduled public JSON Feed import; feed advertises up to 200 newest open notices across 200+ countries. Feed is an aggregator, not the issuing authority. Attribute FreeTender under CC BY 4.0 where required; independently verify every notice and eligibility."},
   {onConflict:"organization_id,source_name,source_url"});
  if(sourceErr)throw sourceErr;
  let inserted=0;
  for(let i=0;i<rows.length;i+=50){const {data,error}=await db.from("sector_opportunities").upsert(rows.slice(i,i+50),
   {onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");if(error)throw error;inserted+=data?.length??0;}
  await db.from("sector_source_runs").update({status:"succeeded",fetched_count:feed.items.length,candidate_count:rows.length,
   inserted_count:inserted,duplicate_count:Math.max(0,rows.length-inserted),rejected_count:rejected,completed_at:new Date().toISOString(),
   result_summary:{feed_version:feed.version??null,feed_title:feed.title??null,items_examined:Math.min(feed.items.length,200),
    aggregator_not_issuer:true,attribution_required:"FreeTender CC BY 4.0 open-data terms; retain original source links"}}).eq("id",runId);
  return Response.json({ok:true,source:SOURCE,feed_items:feed.items.length,candidates:rows.length,inserted,
   duplicates:Math.max(0,rows.length-inserted),rejected,source_verified:false,eligibility_verified:false});
 } catch(e) {
  const message=e instanceof Error?e.message:"FreeTender import failed.";
  if(runId)await db.from("sector_source_runs").update({status:"failed",error_count:1,error_summary:message.slice(0,1000),
   completed_at:new Date().toISOString(),next_retry_at:new Date(Date.now()+15*60*1000).toISOString()}).eq("id",runId);
  await db.from("sector_source_registry").upsert({organization_id:ORG_ID,created_by:null,sector:"public_sector",
   source_name:SOURCE,source_type:"public_feed",source_url:SOURCE_URL,access_mode:"public_no_key",terms_url:TERMS_URL,
   enabled:false,health_status:"degraded",last_checked_at:new Date().toISOString(),last_error:message.slice(0,1000)},
   {onConflict:"organization_id,source_name,source_url"});
  return Response.json({ok:false,source:SOURCE,error:message},{status:502});
 }
}) };
