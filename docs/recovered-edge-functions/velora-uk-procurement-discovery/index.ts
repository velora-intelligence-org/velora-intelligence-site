import { withSupabase } from "npm:@supabase/server@1";
const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const json = (body: unknown, status = 200) => Response.json(body, { status });
const text = (v: unknown) => v == null ? "" : String(v).trim();
const iso = (v: unknown) => { const d = new Date(String(v ?? "")); return v && !Number.isNaN(d.getTime()) ? d.toISOString() : null; };
function sectorOf(value: string) {
  const s=value.toLowerCase();
  const rules:[string,string[]][]=[
    ["technology",["software","cloud","cyber","digital","data","network","it ","technology","system"]],
    ["construction",["construction","building","civil works","infrastructure","maintenance","engineering"]],
    ["energy",["energy","power","electric","solar","oil","gas","renewable"]],
    ["transport",["transport","fleet","vehicle","rail","road","logistics"]],
    ["healthcare",["health","medical","hospital","clinical"]],
    ["education",["education","school","training","university"]],
    ["agriculture",["agriculture","farm","food","crop","livestock"]],
    ["professional_services",["consult","legal","audit","research","advisory","staffing"]]
  ];
  for (const [key,words] of rules) if(words.some(w=>s.includes(w))) return key;
  return "public_sector";
}
async function pages(firstUrl:string, maxPages=3) {
  const out:any[]=[]; let next:string|null=firstUrl; let pageCount=0;
  while(next && pageCount<maxPages) {
    const u=new URL(next);
    if(u.protocol!=="https:" || !["www.find-tender.service.gov.uk","www.contractsfinder.service.gov.uk"].includes(u.hostname)) throw new Error("Unexpected pagination host.");
    const response=await fetch(u.toString(),{headers:{"Accept":"application/json","User-Agent":"VeloraOpportunityDesk/1.0 (+https://velora-intelligence-site.vercel.app)"},
      signal:AbortSignal.timeout(25000)});
    if(!response.ok) throw new Error("HTTP "+response.status+" from "+u.hostname);
    const payload=await response.json();
    if(!Array.isArray(payload.releases)) throw new Error("OCDS response did not include a releases array.");
    out.push(...payload.releases);
    next=payload.links?.next ? String(payload.links.next) : null;
    pageCount++;
  }
  return {releases:out,pages:pageCount,has_more:Boolean(next)};
}
function noticeRow(release:any,source:"fts"|"contracts") {
  const tender=release?.tender||{};
  const id=text(release?.id), ocid=text(release?.ocid);
  const title=text(tender.title);
  if(!id || !title) return null;
  const tags=Array.isArray(release.tag)?release.tag.map(text):[];
  if(!tags.some((x:string)=>["tender","planning","tenderUpdate"].includes(x))) return null;
  const buyer=text(release?.buyer?.name) || text(release?.parties?.find((p:any)=>Array.isArray(p.roles)&&p.roles.includes("buyer"))?.name) || "Not stated";
  const cpv=tender.classification?.description || tender.items?.[0]?.additionalClassifications?.[0]?.description || "";
  const deadline=iso(tender.tenderPeriod?.endDate);
  const published=iso(release.date);
  const description=text(tender.description).slice(0,10000);
  const noticeUrl=source==="fts"
    ? "https://www.find-tender.service.gov.uk/Notice/"+encodeURIComponent(id)
    : "https://www.contractsfinder.service.gov.uk/Notice/"+encodeURIComponent(id);
  const sourceName=source==="fts"?"UK Find a Tender OCDS":"UK Contracts Finder OCDS";
  const licence="Open Government Licence v3.0";
  const excerpt=[
    "Official source: "+sourceName,
    "Notice ID: "+id,
    "Procurement process: "+ocid,
    "Notice stage: "+tags.join(", "),
    "Buyer: "+buyer,
    "Title: "+title,
    "CPV/category: "+text(cpv),
    "Publication date: "+text(published),
    "Tender deadline: "+text(deadline),
    "Licence: "+licence,
    "Original notice: "+noticeUrl
  ].join(" | ").slice(0,3000);
  return {
    organization_id:ORG_ID,created_by:null,sector:sectorOf(title+" "+description+" "+text(cpv)),
    opportunity_type:"UK public procurement notice",title:title.slice(0,240),buyer_or_counterparty:buyer,
    country:"United Kingdom",country_code:"GB",region:"United Kingdom",description:description||excerpt,
    published_at:published,deadline_at:deadline,source_name:sourceName,source_url:noticeUrl,
    evidence_excerpt:excerpt,evidence_captured_at:new Date().toISOString(),source_record_id:id,
    source_reference_id:ocid||id,status:"new",eligibility_status:"unknown",match_score:0,
    match_explanation:{method:"Official UK OCDS procurement feed",notice_tags:tags,ocid,cpv:text(cpv),country_code:"GB",commercial_reuse:"OGL v3.0"},
    duplicate_key:(source==="fts"?"UK_FTS:":"UK_CF:")+(ocid||id)+":"+id,
    source_verified:true,current_status_verification:"unverified",eligible_countries:[],
    next_action:"Check the live notice, tender deadline, supplier qualification, UK and cross-border eligibility, and official bid submission route. No bid is submitted automatically."
  };
}
export default {fetch:withSupabase({auth:"secret:velora_scheduler"},async(req,ctx)=>{
  if(req.method!=="POST") return json({error:"POST required."},405);
  const db=ctx.supabaseAdmin; const now=new Date(); const to=now.toISOString(); const from=new Date(now.getTime()-24*60*60*1000).toISOString();
  const configs=[
    {key:"uk_fts_ocds",name:"UK Find a Tender OCDS Release Package API",url:"https://www.find-tender.service.gov.uk/api/1.0/ocdsReleasePackages?limit=100&updatedFrom="+encodeURIComponent(from)+"&updatedTo="+encodeURIComponent(to),source:"fts" as const},
    {key:"uk_contracts_finder_ocds",name:"UK Contracts Finder OCDS Search API",url:"https://www.contractsfinder.service.gov.uk/Published/Notices/OCDS/Search?publishedFrom="+encodeURIComponent(from)+"&publishedTo="+encodeURIComponent(to)+"&limit=100",source:"contracts" as const}
  ];
  const results:any[]=[];
  for(const config of configs) {
    const started=new Date().toISOString(); const runKey=crypto.randomUUID(); let runId:string|null=null;
    try {
      const {data:run,error:runErr}=await db.from("sector_source_runs").insert({
        organization_id:ORG_ID,source_name:config.name,importer_key:config.key,trigger_type:"scheduled",
        status:"running",idempotency_key:runKey,attempt_number:1,started_at:started,created_by:null
      }).select("id").single();
      if(runErr) throw runErr; runId=run.id;
      const result=await pages(config.url,3);
      const rows=result.releases.map((x:any)=>noticeRow(x,config.source)).filter(Boolean);
      const dedup=new Map<string,any>(); for(const row of rows) dedup.set(row.duplicate_key,row);
      const unique=[...dedup.values()];
      let inserted=0;
      for(let i=0;i<unique.length;i+=50) {
        const {data,error}=await db.from("sector_opportunities").upsert(unique.slice(i,i+50),{
          onConflict:"organization_id,duplicate_key",ignoreDuplicates:true
        }).select("id");
        if(error) throw error; inserted+=data?.length||0;
      }
      const {error:registryError}=await db.from("sector_source_registry").upsert({
        organization_id:ORG_ID,created_by:null,sector:"public_sector",source_name:config.name,
        source_type:"official_api",source_url:config.source==="fts"?"https://www.find-tender.service.gov.uk/api/1.0/ocdsReleasePackages":"https://www.contractsfinder.service.gov.uk/Published/Notices/OCDS/Search",
        access_mode:"public_no_key",terms_url:"https://www.nationalarchives.gov.uk/doc/open-government-licence/version/3/",
        enabled:true,health_status:"healthy",last_checked_at:new Date().toISOString(),last_success_at:new Date().toISOString(),
        last_error:null,coverage_scope:"single_country",country_codes:["GB"],language_codes:["en"],rights_status:"open_data",
        permitted_fields:["notice","buyer","title","description","dates","classification","value","notice_url"],
        refresh_interval_minutes:30,rate_limit_policy:"Sequential polling; max 3 pages per run; retain OGL v3 attribution.",
        notes:"Official UK OCDS API. OGL v3.0 attribution retained. Imported notices remain current-status and eligibility unverified."
      },{onConflict:"organization_id,source_name,source_url"});
      if(registryError) throw registryError;
      const {error:runUpdateError}=await db.from("sector_source_runs").update({
        status:"succeeded",fetched_count:result.releases.length,candidate_count:unique.length,
        inserted_count:inserted,duplicate_count:Math.max(0,unique.length-inserted),error_count:0,
        completed_at:new Date().toISOString(),result_summary:{pages:result.pages,has_more:result.has_more,from,to,imported:inserted,
          licence:"Open Government Licence v3.0",current_status:"unverified",no_submission:true}
      }).eq("id",runId);
      if(runUpdateError) throw runUpdateError;
      results.push({source:config.name,status:"succeeded",pages:result.pages,fetched:result.releases.length,candidates:unique.length,inserted,has_more:result.has_more});
    } catch(e) {
      const message=(e instanceof Error?e.message:String(e)).slice(0,1000);
      if(runId) await db.from("sector_source_runs").update({status:"failed",error_count:1,error_summary:message,completed_at:new Date().toISOString(),next_retry_at:new Date(Date.now()+30*60*1000).toISOString()}).eq("id",runId);
      await db.from("sector_source_registry").upsert({
        organization_id:ORG_ID,created_by:null,sector:"public_sector",source_name:config.name,
        source_type:"official_api",source_url:config.source==="fts"?"https://www.find-tender.service.gov.uk/api/1.0/ocdsReleasePackages":"https://www.contractsfinder.service.gov.uk/Published/Notices/OCDS/Search",
        access_mode:"public_no_key",terms_url:"https://www.nationalarchives.gov.uk/doc/open-government-licence/version/3/",
        enabled:false,health_status:"degraded",last_checked_at:new Date().toISOString(),last_error:message,
        coverage_scope:"single_country",country_codes:["GB"],language_codes:["en"],rights_status:"open_data",
        notes:"Disabled after failed scheduled import; inspect last_error before re-enabling."
      },{onConflict:"organization_id,source_name,source_url"});
      results.push({source:config.name,status:"failed",error:message});
    }
  }
  return json({ok:results.every(x=>x.status==="succeeded"),results,note:"UK public procurement notices only; imported source provenance is recorded, but current open status and bidder eligibility remain unverified. No submissions made."});
})};