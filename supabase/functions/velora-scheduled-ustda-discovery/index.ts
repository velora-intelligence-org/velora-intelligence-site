import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";
const ORG_ID="fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const FEED_URL="https://ustda.gov/feed/?post_type=trade_lead";
const TERMS_URL="https://ustda.gov/ustda-developer-application-programming-interfaces-apis/";
const SOURCE="USTDA Trade Leads public XML feed";
const sectorWords:[string,string[]][]=[
 ["real_estate",["real estate","property","housing","building","commercial space","land development"]],
 ["aviation",["aviation","airport","aircraft","airline","aerospace","hangar","air navigation"]],
 ["energy",["energy","oil","gas","power","electricity","solar","renewable","grid","pipeline","refinery"]],
 ["construction",["construction","infrastructure","road","bridge","civil works","engineering works"]],
 ["technology",["software","artificial intelligence","cybersecurity","data center","digital","information technology","cloud"]],
 ["finance",["banking","finance","insurance","fintech","financial services","payment"]],
 ["agriculture",["agriculture","agricultural","farm","farming","food processing","irrigation","livestock"]],
 ["healthcare",["healthcare","hospital","medical","pharmaceutical","clinic","public health","diagnostic"]],
 ["transport",["transport","logistics","fleet","railway","rail","truck","bus","freight"]],
 ["maritime",["maritime","port","shipping","vessel","shipyard","harbor","harbour"]],
 ["manufacturing",["manufacturing","factory","industrial plant","production line","industrial equipment"]],
 ["mining",["mining","minerals","mineral","quarry","geological","ore"]],
 ["telecoms",["telecommunications","telecom","broadband","fiber optic","fibre optic","mobile network","5g"]],
 ["education",["education","school","university","training","vocational","research institute"]],
 ["professional_services",["consulting","feasibility study","technical assistance","advisory","professional services","capacity building"]],
 ["hospitality",["hotel","hospitality","tourism","resort","travel","visitor"]],
 ["public_sector",["government","municipal","public sector","public procurement","ministry","public works"]]
];
function tag(block:string, name:string):string{
 const escaped=name.replace(/[.*+?^${}()|[\]\\]/g,"\\$&");
 const m=block.match(new RegExp("<"+escaped+"(?:\\s[^>]*)?>([\\s\\S]*?)<\\/"+escaped+">","i"));
 return m?.[1]??"";
}
function decode(v:string):string{
 return v.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g,"$1")
 .replace(/&#(\d+);/g,(_,n)=>String.fromCodePoint(Number(n)))
 .replace(/&#x([0-9a-f]+);/gi,(_,n)=>String.fromCodePoint(parseInt(n,16)))
 .replace(/&amp;/g,"&").replace(/&lt;/g,"<").replace(/&gt;/g,">")
 .replace(/&quot;/g,'"').replace(/&#39;|&apos;/g,"'");
}
function plain(v:string):string{return decode(v).replace(/<script[\s\S]*?<\/script>/gi," ").replace(/<style[\s\S]*?<\/style>/gi," ").replace(/<[^>]+>/g," ").replace(/\s+/g," ").trim();}
function canonical(v:string):string|null{try{const u=new URL(v.trim());if(u.protocol!=="https:")return null;u.hash="";for(const k of [...u.searchParams.keys()])if(/^(utm_|fbclid$|gclid$)/i.test(k))u.searchParams.delete(k);return u.toString();}catch{return null;}}
function dateIso(v:string):string|null{const d=new Date(v);return Number.isNaN(d.getTime())?null:d.toISOString();}
function classify(v:string){const t=v.toLowerCase();let best={sector:"public_sector",hits:[] as string[]};for(const [sector,words] of sectorWords){const hits=words.filter(w=>t.includes(w));if(hits.length>best.hits.length)best={sector,hits};}return best;}
export default {fetch:withSupabase({auth:"secret:velora_scheduler"},async(req,ctx)=>{
 if(req.method!=="POST")return Response.json({error:"POST required."},{status:405});
 const db=ctx.supabaseAdmin;const runKey=crypto.randomUUID();const started=new Date().toISOString();let runId:string|null=null;
 try{
  const registryId=await assertScheduledSourceAllowed(db,ORG_ID,SOURCE,FEED_URL,["title","description","source_url","deadline","eligibility"]);
  const {data:run,error:runErr}=await db.from("sector_source_runs").insert({organization_id:ORG_ID,source_registry_id:registryId,source_name:SOURCE,importer_key:"ustda",trigger_type:"scheduled",status:"running",idempotency_key:runKey,attempt_number:1,started_at:started,created_by:null}).select("id").single();
  if(runErr)throw runErr;runId=run.id;
  const response=await fetch(FEED_URL,{headers:{"Accept":"application/rss+xml, application/xml, text/xml","User-Agent":"VeloraScheduledDiscovery/1.0"},signal:AbortSignal.timeout(20000)});
  if(!response.ok)throw new Error("USTDA feed HTTP "+response.status);
  const xml=await response.text();if(!/<rss|<feed/i.test(xml))throw new Error("USTDA response was not recognisable XML.");
  const blocks=[...xml.matchAll(/<item\b[\s\S]*?<\/item>/gi)].map(m=>m[0]).slice(0,60);
  const now=new Date().toISOString();const rows=[];
  for(const block of blocks){
   const title=plain(tag(block,"title"));const url=canonical(plain(tag(block,"link")));if(!title||!url)continue;
   const desc=tag(block,"description")||tag(block,"content:encoded");const excerpt=(plain(desc)||title).slice(0,2800);
   const guid=(plain(tag(block,"guid"))||url).slice(0,500);const published=dateIso(plain(tag(block,"pubDate")));
   const c=classify(title+" "+excerpt);
   rows.push({organization_id:ORG_ID,created_by:null,sector:c.sector,opportunity_type:"Public trade lead / procurement notice",title:title.slice(0,240),description:excerpt.slice(0,5000),published_at:published,source_name:SOURCE,source_url:url,evidence_excerpt:excerpt,evidence_captured_at:now,source_record_id:guid,status:"new",eligibility_status:"unknown",match_score:0,match_explanation:{method:"USTDA public feed; deterministic keyword classification",sector_keyword_hits:c.hits,eligibility_verified:false,review_required:true},duplicate_key:url,source_verified:false,next_action:"Review the original notice and confirm country, U.S.-company eligibility, partner requirements, geography, deadline and commercial relevance before pursuing."});
  }

  let inserted=0;for(let i=0;i<rows.length;i+=50){const {data,error}=await db.from("sector_opportunities").upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");if(error)throw error;inserted+=data?.length??0;}
  const {error:ledgerErr}=await db.from("sector_source_runs").update({status:"succeeded",fetched_count:blocks.length,candidate_count:rows.length,inserted_count:inserted,duplicate_count:Math.max(0,rows.length-inserted),rejected_count:Math.max(0,blocks.length-rows.length),completed_at:new Date().toISOString(),result_summary:{feed_item_limit:60,eligibility_verified:false}}).eq("id",runId);
  if(ledgerErr)throw ledgerErr;
  return Response.json({ok:true,importer:"USTDA",run_id:runId,feed_items_examined:blocks.length,valid_records:rows.length,inserted,duplicates_or_existing:Math.max(0,rows.length-inserted),note:"USTDA trade leads are generally intended for U.S. companies. Do not treat a lead as eligible for a Nigerian bidder without checking its terms."});
 }catch(e){
  const message=e instanceof Error?e.message:"USTDA scheduled import failed.";
  if(runId)await db.from("sector_source_runs").update({status:"failed",error_count:1,error_summary:message.slice(0,1000),completed_at:new Date().toISOString(),next_retry_at:new Date(Date.now()+15*60*1000).toISOString()}).eq("id",runId);

  return Response.json({ok:false,importer:"USTDA",run_id:runId,error:message},{status:502});
 }
})};