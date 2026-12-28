import { withSupabase } from "npm:@supabase/server@1";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE_NAME = "African Development Bank Project Procurement RSS";
const FEED_URL = "https://www.afdb.org/en/projects-and-operations/procurement.xml";
const DIRECTORY_URL = "https://www.afdb.org/en/rss-feeds";
const ALLOWED_ORIGINS = new Set(["https://odorhenry002.github.io","http://localhost:3000","http://127.0.0.1:3000"]);
const SECTORS: [string,string[]][] = [
 ["real_estate",["real estate","property","housing"]],
 ["aviation",["aviation","airport","aircraft"]],
 ["energy",["energy","oil","gas","power","electricity","solar","renewable","grid","pipeline"]],
 ["construction",["construction","infrastructure","road","bridge","civil works","engineering","building"]],
 ["technology",["software","artificial intelligence","cybersecurity","data center","digital","information technology","cloud","ict"]],
 ["finance",["banking","finance","insurance","fintech","financial services","payment"]],
 ["agriculture",["agriculture","agricultural","farm","food processing","irrigation","livestock"]],
 ["healthcare",["healthcare","hospital","medical","pharmaceutical","clinic","public health","health center","health centre"]],
 ["transport",["transport","logistics","fleet","railway","rail","truck","bus","freight","corridor"]],
 ["maritime",["maritime","port","shipping","vessel","shipyard","harbor","harbour"]],
 ["manufacturing",["manufacturing","factory","industrial plant","production line","industrial equipment"]],
 ["mining",["mining","minerals","mineral","quarry","geological","ore"]],
 ["telecoms",["telecommunications","telecom","broadband","fiber optic","fibre optic","mobile network","5g"]],
 ["education",["education","school","university","training","vocational","research institute"]],
 ["professional_services",["consulting","feasibility study","technical assistance","advisory","professional services","capacity building","audit"]],
 ["hospitality",["hotel","hospitality","tourism","resort","travel"]],
 ["public_sector",["government","municipal","public sector","public procurement","ministry","public works"]]
];
function headers(origin:string|null){
 const allowed=origin&&ALLOWED_ORIGINS.has(origin)?origin:"https://odorhenry002.github.io";
 return {"Access-Control-Allow-Origin":allowed,"Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS","Vary":"Origin"};
}
function decodeXml(s:string){
 return s.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g,"$1").replace(/&amp;/g,"&").replace(/&lt;/g,"<").replace(/&gt;/g,">").replace(/&quot;/g,'"').replace(/&apos;/g,"'").replace(/&#(\d+);/g,(_,n)=>String.fromCodePoint(Number(n))).replace(/&#x([0-9a-f]+);/gi,(_,n)=>String.fromCodePoint(parseInt(n,16))).replace(/<[^>]+>/g," ").replace(/\s+/g," ").trim();
}
function tag(block:string,name:string){
 const re=new RegExp("<"+name+"(?:\\s[^>]*)?>([\\s\\S]*?)<\\/"+name+"\\s*>","i");
 const m=block.match(re);return m?decodeXml(m[1]):"";
}
function httpsAfdb(value:string){
 try{const u=new URL(value);const host=u.hostname.toLowerCase();const trusted=host==="afdb.org"||host.endsWith(".afdb.org");return u.protocol==="https:"&&trusted?u.toString():null}catch{return null}
}
function dateValue(value:string):string|null{
 if(!value)return null;const d=new Date(value);if(Number.isNaN(d.getTime()))return null;
 const y=d.getUTCFullYear();return y>=2020&&y<=2100?d.toISOString():null;
}
function guessDeadline(text:string):string|null{
 const m=text.match(/(?:deadline|closing date|submission deadline|date limite|date de clôture|date limite de soumission)[^\d]{0,50}(\d{1,2}[\s/-][A-Za-z]{3,12}[\s,/-]+\d{4}|\d{4}-\d{2}-\d{2}|\d{1,2}\/\d{1,2}\/\d{4})/i);
 return m?dateValue(m[1]):null;
}
function classify(value:string){
 const lower=value.toLowerCase();let best={sector:"public_sector",hits:[] as string[]};
 for(const [sector,words] of SECTORS){const hits=words.filter(w=>lower.includes(w));if(hits.length>best.hits.length)best={sector,hits}}
 return best;
}
function kind(title:string){
 const t=title.toLowerCase();
 if(/contract award|attribution de contrat|award of contract/.test(t))return "award";
 if(/general procurement notice|\bgpn\b|\bagpm\b|procurement plan|plan de passation/.test(t))return "planning";
 if(/specific procurement notice|\bspn\b|invitation for bids|\bifb\b|\baoi\b|\baao\b|request for bids|\brfb\b|request for proposals|\brfp\b/.test(t))return "solicitation";
 if(/expression of interest|\beoi\b|\bami\b|manifestation d'intérêt/.test(t))return "expression_of_interest";
 return "other";
}
function inferCountry(title:string,description:string){
 const text=(title+" "+description).toLowerCase();
 const countries=["Nigeria","Ghana","Cameroon","Kenya","Uganda","Rwanda","Senegal","Sierra Leone","Liberia","South Africa","Tanzania","Zambia","Zimbabwe","Ethiopia","Egypt","Morocco","Côte d'Ivoire","Cote d'Ivoire","Benin","Togo","Niger","Mali","Burkina Faso","Gambia","Malawi","Mozambique","Angola","Namibia","Botswana","Lesotho","Eswatini","Somalia","South Sudan","Sudan","Chad","Guinea","Guinea-Bissau","Gabon","Congo","Democratic Republic of the Congo","Central African Republic","Madagascar","Mauritania","Djibouti","Eritrea","Burundi","Comoros","Seychelles","Mauritius","Tunisia","Algeria","Libya"];
 const found=countries.filter(c=>text.includes(c.toLowerCase()));
 return found.length===1?found[0]:null;
}
export default {
 fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
  const cors=headers(req.headers.get("Origin"));
  if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
  if(req.method!=="POST")return Response.json({error:"POST required."},{status:405,headers:cors});
  const db=ctx.supabaseAdmin;
  let runId:string|null=null;
  const orgId=ORG_ID;
  try{
   const {data:registry,error:re}=await db.from("sector_source_registry").upsert({
   organization_id:orgId,created_by:null,sector:"public_sector",source_name:SOURCE_NAME,
   source_type:"public_portal",source_url:FEED_URL,access_mode:"public_no_key",terms_url:DIRECTORY_URL,
   enabled:false,health_status:"not_tested",
   notes:"Scheduled official AfDB Project Procurement RSS import. Only solicitations and expressions of interest are ingested; awards and planning notices are excluded. Feed presence is not proof of current availability; original notice and eligibility review remain mandatory."
  },{onConflict:"organization_id,source_name,source_url"}).select("id").single();
  if(re)throw re;
  const started=new Date().toISOString();
  const {data:run,error:runErr}=await db.from("sector_source_runs").insert({
   organization_id:orgId,source_registry_id:registry.id,source_name:SOURCE_NAME,
   importer_key:"afdb_project_procurement_rss",trigger_type:"scheduled",status:"running",
   idempotency_key:crypto.randomUUID(),attempt_number:1,started_at:started,created_by:null,
   result_summary:{feed:FEED_URL,mode:"scheduled automatic",source:"African Development Bank"}
  }).select("id").single();
  if(runErr)throw runErr;runId=run.id;
  const response=await fetch(FEED_URL,{headers:{"Accept":"application/rss+xml, application/xml, text/xml","User-Agent":"Velora-Procurement-Monitor/1.0"},signal:AbortSignal.timeout(25000)});
  if(!response.ok)throw new Error("AfDB RSS returned HTTP "+response.status);
  const xml=await response.text();
  if(xml.length>5*1024*1024)throw new Error("AfDB RSS response exceeded 5 MB limit.");
  if(!/<(?:rss|feed|rdf:RDF)\b/i.test(xml))throw new Error("AfDB endpoint did not return a recognised RSS/Atom document.");
  const blocks=[...xml.matchAll(/<item\b[^>]*>([\s\S]*?)<\/item>/gi)].map(m=>m[1]);
  if(!blocks.length)throw new Error("No RSS item entries were found in the AfDB feed.");
  const rows:any[]=[];let skipped=0,invalid=0,old=0;
  for(const block of blocks.slice(0,100)){
   const title=tag(block,"title");
   const linkRaw=tag(block,"link");
   const link=httpsAfdb(linkRaw);
   const description=tag(block,"description");
   const guid=tag(block,"guid")||linkRaw||title;
   const pub=tag(block,"pubDate");
   const published=dateValue(pub);
   if(!title||!link||!guid){invalid++;continue}
   const type=kind(title+" "+description);
   if(!["solicitation","expression_of_interest"].includes(type)){skipped++;continue}
   if(published&&new Date(published).getTime()<Date.now()-400*24*60*60*1000){old++;continue}
   const classification=classify(title+" "+description);
   const country=inferCountry(title,description);
   const deadline=guessDeadline(description);
   const excerpt=("AfDB RSS title: "+title+" | Published: "+(published??"Not stated")+" | Type: "+type+" | Country signal: "+(country??"Not uniquely identified")+" | RSS item: "+guid).slice(0,2800);
   rows.push({
    organization_id:orgId,created_by:null,sector:classification.sector,
    opportunity_type:"AfDB "+(type==="solicitation"?"procurement solicitation":"expression of interest")+" (review required)",
    title:title.slice(0,240),buyer_or_counterparty:"African Development Bank financed project / implementing agency",
    country,description:(description||title).slice(0,5000),deadline_at:deadline,published_at:published,
    source_name:SOURCE_NAME,source_url:link,evidence_excerpt:excerpt,evidence_captured_at:new Date().toISOString(),
    source_record_id:guid.slice(0,500),status:"new",eligibility_status:"unknown",match_score:0,
    match_explanation:{method:"Official AfDB project procurement RSS; conservative notice-type filter",notice_type:type,
     sector_keyword_hits:classification.hits,country_signal:country,source_verified:false,eligibility_verified:false,
     current_availability_verified:false,review_required:true,
     caution:"RSS presence does not prove the notice remains open. Check the original AfDB notice, submission deadline, procurement method, country, bidder eligibility and project-specific requirements."},
    duplicate_key:"AFDB:"+guid,source_verified:false,
    next_action:"Open the original AfDB notice and verify live status, deadline, country and bidder eligibility before pursuing."
   });
  }
  let inserted=0;
  for(let i=0;i<rows.length;i+=40){
   const {data,error}=await db.from("sector_opportunities").upsert(rows.slice(i,i+40),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");
   if(error)throw error;inserted+=data?.length??0;
  }
  const summary={feed:FEED_URL,items_seen:blocks.length,items_processed:Math.min(blocks.length,100),candidate_notices:rows.length,inserted,duplicates_or_existing:Math.max(0,rows.length-inserted),skipped_non_solicitation_or_award:skipped,invalid_items:invalid,old_items:old,deadline_missing:rows.filter(r=>!r.deadline_at).length,mode:"scheduled automatic"};
  const {error:regUpdate}=await db.from("sector_source_registry").update({
   enabled:true,health_status:"healthy",last_checked_at:new Date().toISOString(),last_success_at:new Date().toISOString(),last_error:null,
   notes:"Official AfDB Project Procurement RSS fetched successfully by scheduled importer. Candidate types are solicitations and expressions of interest; awards and planning notices excluded. RSS presence is not proof of current availability. Original notice and eligibility verification mandatory."
  }).eq("id",registry.id);
  if(regUpdate)throw regUpdate;
  const {error:ledger}=await db.from("sector_source_runs").update({
   status:"succeeded",fetched_count:blocks.length,candidate_count:rows.length,inserted_count:inserted,
   duplicate_count:Math.max(0,rows.length-inserted),rejected_count:skipped+invalid+old,
   completed_at:new Date().toISOString(),result_summary:summary
  }).eq("id",runId);
  if(ledger)throw ledger;
  return Response.json({ok:true,importer:SOURCE_NAME,run_id:runId,...summary,
   note:"Records remain source-unverified and eligibility-unknown. Confirm each original notice before action."},{headers:cors});
 }catch(e){
  const message=e instanceof Error?e.message:"AfDB import failed.";
  if(runId)await db.from("sector_source_runs").update({status:"failed",error_count:1,error_summary:message.slice(0,1000),completed_at:new Date().toISOString(),next_retry_at:new Date(Date.now()+60*60*1000).toISOString()}).eq("id",runId);
  if(orgId)await db.from("sector_source_registry").update({enabled:false,health_status:"degraded",last_checked_at:new Date().toISOString(),last_error:message.slice(0,1000)}).eq("organization_id",orgId).eq("source_name",SOURCE_NAME);
  return Response.json({ok:false,importer:SOURCE_NAME,error:message},{status:502,headers:cors});
 }

  })
};