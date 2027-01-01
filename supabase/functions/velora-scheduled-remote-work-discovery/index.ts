import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";
const ORG_ID="fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
function canon(v:unknown){try{const u=new URL(String(v||""));if(u.protocol!=="https:"||u.username||u.password)return"";u.hash="";for(const k of [...u.searchParams.keys()])if(/^utm_/i.test(k)||/^(fbclid|gclid|dclid|mc_cid|mc_eid|_ga)$/i.test(k))u.searchParams.delete(k);u.searchParams.sort();return u.href}catch{return""}}
function txt(v:unknown):string{if(v==null)return"";if(Array.isArray(v))return v.map(txt).filter(Boolean).join(", ");if(typeof v==="object")return Object.values(v as Record<string,unknown>).map(txt).filter(Boolean).join(", ");return String(v)}
function date(v:unknown):string|null{if(v===null||v===undefined||v==='')return null;const n=typeof v==='number'&&v<1000000000000?v*1000:v;const d=new Date(n as any);return Number.isNaN(d.getTime())?null:d.toISOString()}
function errorText(e:unknown):string{if(e instanceof Error)return e.message;if(e&&typeof e==="object"){const o=e as Record<string,unknown>;const parts=[o.message,o.details,o.hint,o.code].filter(Boolean).map(String);return parts.join(" | ")||JSON.stringify(o)}return String(e)||"Unknown error"}
function decode(v:string){return v.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g,"$1").replace(/&#(\d+);/g,(_m,n)=>String.fromCodePoint(Number(n))).replace(/&#x([0-9a-f]+);/gi,(_m,n)=>String.fromCodePoint(parseInt(n,16))).replace(/&amp;/g,"&").replace(/&lt;/g,"<").replace(/&gt;/g,">").replace(/&quot;/g,'"').replace(/&apos;/g,"'")}
function tag(item:string,name:string){const m=item.match(new RegExp("<"+name+"(?:\\s[^>]*)?>([\\s\\S]*?)</"+name+">","i"));return m?decode(m[1].trim()).replace(/<[^>]+>/g," ").replace(/\s+/g," ").trim():""}
function sectorOf(s:string){const t=s.toLowerCase();const rules:[string,string[]][]=[["technology",["software","developer","engineer","cybersecurity","cloud","data","ai ","machine learning","devops","it support"]],["finance",["accountant","finance","financial","bookkeeping","insurance"]],["education",["teacher","tutor","education","curriculum","instructional"]],["professional_services",["consultant","virtual assistant","research","writing","editor","marketing","sales","customer support","project manager","legal"]],["healthcare",["medical","healthcare","nurse","clinical"]],["design",["designer","graphic","ux","ui","video editor"]]];for(const [sec,words] of rules)if(words.some(w=>t.includes(w)))return sec==="design"?"technology":sec;return"professional_services"}
async function get(name:string,url:string,extract:(x:any)=>any[]){const c=new AbortController();const timer=setTimeout(()=>c.abort(),12000);try{const r=await fetch(url,{headers:{"Accept":"application/json","User-Agent":"VeloraOpportunityDesk/1.0"},signal:c.signal});if(!r.ok)throw Error("HTTP "+r.status);const p=await r.json();return{name,items:extract(p),error:null as string|null}}catch(e){return{name,items:[],error:e instanceof Error?e.message:String(e)}}finally{clearTimeout(timer)}}

export default {fetch:withSupabase({auth:"secret:velora_scheduler"},async(req,ctx)=>{
 if(req.method!=="POST")return Response.json({error:"POST required."},{status:405});
 const db=ctx.supabaseAdmin;const runKey=crypto.randomUUID();const started=new Date().toISOString();let runId:string|null=null;let fetchedCount=0,candidateCount=0,insertedCount=0,rejectedCount=0,errorCount=0;
 try{
  const sourceName="Himalayas";
  const sourceUrl="https://himalayas.app/jobs/api?limit=20";
  const sourceRegistryId=await assertScheduledSourceAllowed(db,ORG_ID,sourceName,sourceUrl,
    ["title","companyName","locationRestrictions","timezoneRestrictions","categories","employmentType","pubDate","expiryDate","applicationLink","guid","description"]);
  const {data:run,error:runErr}=await db.from("sector_source_runs").insert({organization_id:ORG_ID,source_registry_id:sourceRegistryId,source_name:sourceName,importer_key:"remote_work_himalayas",trigger_type:"scheduled",status:"running",idempotency_key:runKey,lease_token:runKey,heartbeat_at:started,attempt_number:1,started_at:started,created_by:null}).select("id").single();
  if(runErr)throw runErr;runId=run.id;
  const feeds=await Promise.all([
   get("Himalayas",sourceUrl,d=>Array.isArray(d.jobs)?d.jobs.map((x:any)=>({title:x.title,company:x.companyName,location:Array.isArray(x.locationRestrictions)&&x.locationRestrictions.length?x.locationRestrictions.join(", "):"Remote — verify country eligibility",url:x.applicationLink,guid:x.guid,expiryDate:x.expiryDate,tags:[...(x.categories||[]),x.employmentType||""].filter(Boolean).join(", "),date:x.pubDate})):[])
  ]);
  const {data:feedHeartbeatOk,error:feedHeartbeatError}=await db.rpc("velora_heartbeat_source_run",{p_run_id:runId,p_lease_token:runKey});if(feedHeartbeatError||feedHeartbeatOk!==true)throw new Error("Remote-work importer lost its lease after feed retrieval.");
  const all=feeds.flatMap(f=>f.items.map((x:any)=>({...x,source:f.name})));fetchedCount=all.length;const seen=new Set<string>();const rows:any[]=[];const now=new Date().toISOString();
  for(const j of all){const link=String(j.url||"").trim();const guid=txt(j.guid).trim();const title=txt(j.title).trim();if(!link||!/^https:\/\//i.test(link)||!guid||!title||seen.has(guid))continue;seen.add(guid);const published=date(j.date);const expiry=date(j.expiryDate);if(published&&Date.now()-Date.parse(published)>45*86400000)continue;
   const evidence=["Listing title: "+title,"Company: "+(txt(j.company)||"Not supplied"),"Location restrictions/location: "+(txt(j.location)||"Not supplied"),"Skills/categories: "+(txt(j.tags)||"Not supplied"),"Publication date: "+(published||"Not supplied"),"Listing expiry: "+(expiry||"Not supplied"),"Application link (preserve unchanged): "+link,"Source: Himalayas (https://himalayas.app)"].join(" | ").slice(0,2500);
   rows.push({organization_id:ORG_ID,created_by:null,sector:sectorOf(title+" "+txt(j.tags)),opportunity_type:"Remote employment / freelance contract",title:title.slice(0,240),buyer_or_counterparty:txt(j.company)||null,country:txt(j.location)||"Remote — country eligibility unknown",description:evidence,published_at:published,source_name:"Himalayas",source_url:"https://himalayas.app",submission_url:link,evidence_excerpt:evidence,evidence_captured_at:now,source_record_id:guid,status:"new",eligibility_status:"unknown",match_score:0,match_explanation:{method:"Himalayas public API",source:"Himalayas",source_credit_url:"https://himalayas.app",himalayas_guid:guid,application_link_preserved_unchanged:true,listing_expiry:expiry,skills:txt(j.tags),country_eligibility_verified:false,age_filter_days:45},duplicate_key:"HIMALAYAS:"+guid,source_verified:false,current_status_verification:"unverified",next_action:"Check current status with the official Himalayas single-job API before preparing an application. Use submission_url exactly as supplied by Himalayas; display the Himalayas source link. Verify eligible country and work authorisation."});
  }
  candidateCount=rows.length;rejectedCount=Math.max(0,all.length-rows.length);
  let inserted=0;for(let i=0;i<rows.length;i+=50){const {data:heartbeatOk,error:heartbeatError}=await db.rpc("velora_heartbeat_source_run",{p_run_id:runId,p_lease_token:runKey});if(heartbeatError||heartbeatOk!==true)throw new Error("Remote-work importer lost its lease before an opportunity batch.");const {data,error}=await db.from("sector_opportunities").upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");if(error)throw error;inserted+=data?.length??0;insertedCount=inserted;}
  const feedErrors=feeds.filter(f=>f.error).map(f=>f.name+": "+f.error);errorCount=feedErrors.length;
  const {data:finalized,error:ledgerErr}=await db.rpc("velora_finalize_source_run",{p_run_id:runId,p_lease_token:runKey,p_status:feedErrors.length?"partial":"succeeded",p_fetched_count:all.length,p_candidate_count:rows.length,p_inserted_count:inserted,p_duplicate_count:Math.max(0,rows.length-inserted),p_rejected_count:Math.max(0,all.length-rows.length),p_error_count:feedErrors.length,p_error_summary:feedErrors.join("; ")||null,p_next_retry_at:null,p_result_summary:{feeds:feeds.map(f=>({source:f.name,items:f.items.length,error:f.error})),recent_filter_days:45}});if(ledgerErr)throw ledgerErr;if(finalized!==true)throw new Error("Remote-work importer lost ownership before finalization.");
  return Response.json({ok:true,run_id:runId,feeds:feeds.map(f=>({source:f.name,records:f.items.length,error:f.error})),records_examined:all.length,valid_recent_unique:rows.length,inserted,duplicates_or_existing:rows.length-inserted,note:"Remote listings are unverified; country eligibility is not guaranteed. No applications were submitted."});
 }catch(e){
  const message=errorText(e);
  console.error("Velora remote-work scheduled discovery failed:",message);
  let finalizationError:string|null=null;
  if(runId){
   const {data:finalized,error:finalizeError}=await db.rpc("velora_finalize_source_run",{
    p_run_id:runId,p_lease_token:runKey,p_status:"failed",p_fetched_count:fetchedCount,
    p_candidate_count:candidateCount,p_inserted_count:insertedCount,
    p_duplicate_count:Math.max(0,candidateCount-insertedCount),p_rejected_count:rejectedCount,
    p_error_count:Math.max(1,errorCount),p_error_summary:message.slice(0,1000),
    p_next_retry_at:new Date(Date.now()+15*60*1000).toISOString(),
    p_result_summary:{partial:true,fetched_count:fetchedCount,candidate_count:candidateCount,inserted_count:insertedCount}
   });
   if(finalizeError)finalizationError=finalizeError.message;
   else if(finalized!==true)finalizationError="Source-run failure finalization did not confirm lease ownership.";
   if(finalizationError)console.error("Remote-work source-run failure finalization failed:",finalizationError);
  }
  return Response.json({ok:false,run_id:runId,error:message,finalization_error:finalizationError},{status:502});
 }
})};