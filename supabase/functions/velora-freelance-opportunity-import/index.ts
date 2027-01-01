import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";

const cors={"Access-Control-Allow-Origin":"https://odorhenry002.github.io","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Vary":"Origin"};
const json=(x:unknown,s=200)=>new Response(JSON.stringify(x),{status:s,headers:{...cors,"Content-Type":"application/json"}});
function canon(v:unknown){try{const u=new URL(String(v||""));if(u.protocol!=="https:"||u.username||u.password)return"";u.hash="";for(const k of [...u.searchParams.keys()])if(/^utm_/i.test(k)||/^(fbclid|gclid|dclid|mc_cid|mc_eid|_ga)$/i.test(k))u.searchParams.delete(k);u.searchParams.sort();return u.href}catch{return""}}
function txt(v:unknown):string{if(v==null)return"";if(Array.isArray(v))return v.map(txt).filter(Boolean).join(", ");if(typeof v==="object")return Object.values(v as Record<string,unknown>).map(txt).filter(Boolean).join(", ");return String(v)}
function date(v:unknown):string|null{if(v===null||v===undefined||v==='')return null;const n=typeof v==='number'&&v<1000000000000?v*1000:v;const d=new Date(n as any);return Number.isNaN(d.getTime())?null:d.toISOString()}
function decode(v:string){return v.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g,"$1").replace(/&#(\d+);/g,(_m,n)=>String.fromCodePoint(Number(n))).replace(/&#x([0-9a-f]+);/gi,(_m,n)=>String.fromCodePoint(parseInt(n,16))).replace(/&amp;/g,"&").replace(/&lt;/g,"<").replace(/&gt;/g,">").replace(/&quot;/g,'"').replace(/&apos;/g,"'")}
function tag(item:string,name:string){const m=item.match(new RegExp("<"+name+"(?:\\s[^>]*)?>([\\s\\S]*?)</"+name+">","i"));return m?decode(m[1].trim()).replace(/<[^>]+>/g," ").replace(/\s+/g," ").trim():""}
function sectorOf(s:string){const t=s.toLowerCase();const rules:[string,string[]][]=[["technology",["software","developer","engineer","cybersecurity","cloud","data","ai ","machine learning","devops","it support"]],["finance",["accountant","finance","financial","bookkeeping","insurance"]],["education",["teacher","tutor","education","curriculum","instructional"]],["professional_services",["consultant","virtual assistant","research","writing","editor","marketing","sales","customer support","project manager","legal"]],["healthcare",["medical","healthcare","nurse","clinical"]],["design",["designer","graphic","ux","ui","video editor"]]];for(const [sec,words] of rules)if(words.some(w=>t.includes(w)))return sec==="design"?"technology":sec;return"professional_services"}
async function get(name:string,url:string,extract:(x:any)=>any[]){const c=new AbortController();const timer=setTimeout(()=>c.abort(),12000);try{const r=await fetch(url,{headers:{"Accept":"application/json","User-Agent":"VeloraOpportunityDesk/1.0"},signal:c.signal});if(!r.ok)throw Error("HTTP "+r.status);const p=await r.json();return{name,items:extract(p)}}catch(e){return{name,items:[],error:e instanceof Error?e.message:String(e)}}finally{clearTimeout(timer)}}
async function rss(name:string,url:string){
 const c=new AbortController();const timer=setTimeout(()=>c.abort(),12000);
 try{const r=await fetch(url,{headers:{"Accept":"application/rss+xml, application/xml, text/xml","User-Agent":"VeloraOpportunityDesk/1.0"},signal:c.signal});if(!r.ok)throw Error("HTTP "+r.status);const xml=await r.text();
 return{name,items:[...xml.matchAll(/<item\b[^>]*>([\s\S]*?)<\/item>/gi)].map(m=>{const item=m[1];return{title:tag(item,"title"),company:"",location:"Not stated — check original listing",url:tag(item,"link"),tags:tag(item,"category"),date:tag(item,"pubDate")}})};
 }catch(e){return{name,items:[],error:e instanceof Error?e.message:String(e)}}finally{clearTimeout(timer)}
}
async function wwr(){const c=new AbortController();const timer=setTimeout(()=>c.abort(),12000);try{const r=await fetch("https://weworkremotely.com/remote-jobs.rss",{headers:{"Accept":"application/rss+xml, application/xml, text/xml","User-Agent":"VeloraOpportunityDesk/1.0"},signal:c.signal});if(!r.ok)throw Error("HTTP "+r.status);const xml=await r.text();return{name:"We Work Remotely",items:[...xml.matchAll(/<item\b[^>]*>([\s\S]*?)<\/item>/gi)].map(m=>{const item=m[1],raw=tag(item,"title"),split=raw.match(/^(.+?):\s+(.+)$/);return{title:split?split[2]:raw,company:split?split[1]:"",location:[tag(item,"region"),tag(item,"country"),tag(item,"state")].filter(Boolean).join(", ")||"Remote — verify country eligibility",url:tag(item,"link"),tags:[tag(item,"category"),tag(item,"skills")].filter(Boolean).join(", "),date:tag(item,"pubDate")}})}}catch(e){return{name:"We Work Remotely",items:[],error:e instanceof Error?e.message:String(e)}}finally{clearTimeout(timer)}}
Deno.serve(async(req)=>{if(req.method==="OPTIONS")return new Response("ok",{headers:cors});if(req.method!=="POST")return json({error:"POST required."},405);if(req.headers.get("origin")!=="https://odorhenry002.github.io")return json({error:"Origin not allowed."},403);
 const auth=req.headers.get("Authorization")||"";if(!auth.startsWith("Bearer "))return json({error:"Sign in required."},401);
 const url=Deno.env.get("SUPABASE_URL"),anon=_publishable||Deno.env.get("SUPABASE_PUBLISHABLE_KEY");if(!url||!anon)return json({error:"Supabase configuration unavailable."},503);
 const db=createClient(url,anon,{global:{headers:{Authorization:auth}},auth:{persistSession:false,autoRefreshToken:false}});
 let registryDb:any=null;let runId:string|null=null;const runKey=crypto.randomUUID();let fetchedCount=0,candidateCount=0,insertedCount=0,errorCount=0;
 try{const {data:u,error:ue}=await db.auth.getUser();if(ue||!u.user)return json({error:"Session invalid or expired."},401);
 const {data:members,error:me}=await db.from("organization_members").select("organization_id,organizations(name)").eq("user_id",u.user.id).order("created_at",{ascending:true});if(me)throw me;if(!members?.length)return json({error:"No workspace membership found."},403);
 const m=members.find((x:any)=>String(x.organizations?.name||"").trim()==="VELORA INTELLIGENCE")||members[0];const org=m.organization_id;
 const serviceRoleKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");if(!serviceRoleKey)return json({error:"Trusted source-registry writer is unavailable."},503);
 registryDb=createClient(url,serviceRoleKey,{auth:{persistSession:false,autoRefreshToken:false}});
 const sourceName="Himalayas";
 const sourceUrl="https://himalayas.app/jobs/api?limit=20";
 const sourceRegistryId=await assertScheduledSourceAllowed(registryDb,org,sourceName,sourceUrl,
  ["title","companyName","locationRestrictions","timezoneRestrictions","categories","employmentType","pubDate","expiryDate","applicationLink","guid","description"]);
 const {data:sourceRun,error:sourceRunError}=await registryDb.from("sector_source_runs").insert({
  organization_id:org,source_registry_id:sourceRegistryId,source_name:sourceName,
  importer_key:"freelance_himalayas",trigger_type:"manual",status:"running",
  idempotency_key:runKey,lease_token:runKey,heartbeat_at:new Date().toISOString(),
  attempt_number:1,started_at:new Date().toISOString(),created_by:u.user.id
 }).select("id").single();
 if(sourceRunError)throw sourceRunError;
 runId=sourceRun.id;
 const assertLease=async()=>{
  const {data,error}=await registryDb.rpc("velora_heartbeat_source_run",{p_run_id:runId,p_lease_token:runKey});
  if(error||data!==true)throw new Error("Himalayas freelance importer lost source-run lease ownership.");
 };
 const feeds=await Promise.all([
  get("Himalayas",sourceUrl,d=>Array.isArray(d.jobs)?d.jobs.map((x:any)=>({title:x.title,company:x.companyName,location:Array.isArray(x.locationRestrictions)&&x.locationRestrictions.length?x.locationRestrictions.join(", "):"Remote — verify country eligibility",url:x.applicationLink,guid:x.guid,expiryDate:x.expiryDate,tags:[...(x.categories||[]),x.employmentType||""].filter(Boolean).join(", "),date:x.pubDate})):[])
 ]);
 await assertLease();
 const all=feeds.flatMap(f=>f.items.map((x:any)=>({...x,source:f.name})));
 fetchedCount=all.length;const seen=new Set<string>();const rows:any[]=[];const now=new Date().toISOString();
 for(const j of all){const link=String(j.url||"").trim();const guid=txt(j.guid).trim();const title=txt(j.title).trim();if(!link||!/^https:\/\//i.test(link)||!guid||!title||seen.has(guid))continue;seen.add(guid);const published=date(j.date);const expiry=date(j.expiryDate);if(published&&Date.now()-Date.parse(published)>45*86400000)continue;
 const evidence=[ "Listing title: "+title,"Company: "+(txt(j.company)||"Not supplied"),"Location restrictions/location: "+(txt(j.location)||"Not supplied"),"Skills/categories: "+(txt(j.tags)||"Not supplied"),"Publication date: "+(published||"Not supplied"),"Listing expiry: "+(expiry||"Not supplied"),"Application link (preserve unchanged): "+link,"Source: Himalayas (https://himalayas.app)" ].join(" | ").slice(0,2500);
 const isFreelance=/freelance/i.test(j.source+" "+txt(j.tags)+" "+title);
 const engagement=/hourly/i.test(txt(j.tags))?"hourly":/contract/i.test(txt(j.tags)+" "+title)?"contract":isFreelance?"project-based":null;
 const sector=sectorOf(title+" "+txt(j.tags));
 const nextAction="Open the original listing; verify current availability, eligible countries, engagement type, published compensation, qualification requirements, deadline and official submission route. Record partnership or commission terms only if the source states them.";
 rows.push({organization_id:org,created_by:u.user.id,sector,opportunity_type:isFreelance?"Freelance project":"Remote employment / contract",opportunity_category:isFreelance?"freelance_project":"remote_contract",title:title.slice(0,240),buyer_or_counterparty:txt(j.company)||null,country:txt(j.location)||"Remote — country eligibility unknown",description:evidence,published_at:published,source_name:"Himalayas",original_source_name:"Himalayas",source_url:"https://himalayas.app",submission_route:"Original listing page; inspect for the publisher's application/proposal instructions.",submission_url:link,eligibility_summary:"Unknown from feed metadata. Confirm eligible residence/countries and any work-authorisation rules on the original listing.",eligibility_requirements:"Not fully extracted from public feed; verify mandatory criteria at the original source.",qualification_requirements:txt(j.tags)||"Not supplied by feed; review original listing.",published_value:null,published_currency:null,partnership_commission_route:"Not stated in feed; check original listing for subcontracting, referral or commission terms.",engagement_type:engagement,work_arrangement:"remote",eligible_countries:[],compensation_min:null,compensation_max:null,compensation_currency:null,payment_terms:null,current_status_verification:"unverified",evidence_excerpt:evidence,evidence_captured_at:now,source_record_id:guid,deadline_at:null,status:"new",eligibility_status:"unknown",match_score:0,match_explanation:{method:"Himalayas public API",source:"Himalayas",source_credit_url:"https://himalayas.app",himalayas_guid:guid,application_link_preserved_unchanged:true,listing_expiry:expiry,skills:txt(j.tags),country_eligibility_verified:false,age_filter_days:45},duplicate_key:"HIMALAYAS:"+guid,source_verified:false,next_action:nextAction});
 }
 candidateCount=rows.length;
 let saved=0;for(let i=0;i<rows.length;i+=50){await assertLease();const {data,error}=await db.from("sector_opportunities").upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");if(error)throw error;saved+=(data||[]).length;insertedCount=saved;}
 const feedErrors=feeds.filter(f=>f.error);
 errorCount=feedErrors.length;
 await assertLease();
 const {data:finalized,error:runUpdateError}=await registryDb.rpc("velora_finalize_source_run",{
  p_run_id:runId,p_lease_token:runKey,p_status:feedErrors.length?"partial":"succeeded",
  p_fetched_count:all.length,p_candidate_count:rows.length,p_inserted_count:saved,
  p_duplicate_count:Math.max(0,rows.length-saved),p_rejected_count:Math.max(0,all.length-rows.length),
  p_error_count:feedErrors.length,p_error_summary:feedErrors.map(f=>f.name+": "+f.error).join("; ")||null,
  p_next_retry_at:null,p_result_summary:{source:sourceName,feed_records:feeds.map(f=>({source:f.name,items:f.items.length,error:f.error||null}))}
 });
 if(runUpdateError)throw runUpdateError;
 if(finalized!==true)throw new Error("Himalayas freelance importer lost source-run lease before finalization.");
 return json({ok:true,feeds:feeds.map(f=>({source:f.name,records:f.items.length,error:f.error||null})),records_examined:all.length,valid_recent_unique:rows.length,new_records_saved:saved,duplicates_or_existing:rows.length-saved,note:"Remote listings are not guaranteed to accept Nigerian applicants. No application was submitted; all imported records remain unverified."});
 }catch(e){const message=e instanceof Error?e.message:"Freelance import failed.";
  let finalizationError:string|null=null;
  if(runId&&registryDb){
   const {data:finalized,error:finalizeError}=await registryDb.rpc("velora_finalize_source_run",{
    p_run_id:runId,p_lease_token:runKey,p_status:"failed",
    p_fetched_count:fetchedCount,p_candidate_count:candidateCount,p_inserted_count:insertedCount,
    p_duplicate_count:Math.max(0,candidateCount-insertedCount),p_rejected_count:0,
    p_error_count:Math.max(1,errorCount),p_error_summary:message.slice(0,1000),p_next_retry_at:null,
    p_result_summary:{partial:true,fetched_count:fetchedCount,candidate_count:candidateCount,inserted_count:insertedCount}
   });
   if(finalizeError)finalizationError=finalizeError.message;
   else if(finalized!==true)finalizationError="Source-run failure finalization did not confirm lease ownership.";
   if(finalizationError)console.error("Himalayas freelance source-run failure finalization failed:",finalizationError);
  }
  return json({error:message,finalization_error:finalizationError},502)
 }});
