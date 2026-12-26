import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";

const ORIGIN="https://odorhenry002.github.io";
const API="https://kadppa-backend-972168318932.us-central1.run.app/api/v1/exports/oc4ids";
const PORTAL="https://ipdata.kdsg.gov.ng/public/open-data";
const SOURCE="Kaduna State Open Contracting Infrastructure API";
const cors={"Access-Control-Allow-Origin":ORIGIN,"Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Vary":"Origin"};
const json=(v:unknown,status=200)=>new Response(JSON.stringify(v),{status,headers:{...cors,"Content-Type":"application/json"}});
const sectors:[string,string[]][]=[
["real_estate",["property","housing","real estate","land"]],
["aviation",["airport","aviation","aircraft"]],
["energy",["energy","power","electricity","solar","oil","gas","pipeline"]],
["construction",["construction","road","bridge","building","infrastructure","water works"]],
["technology",["software","digital","ict","cybersecurity","data centre","data center"]],
["finance",["banking","finance","insurance"]],
["agriculture",["agriculture","farm","irrigation","food"]],
["healthcare",["hospital","health","medical","clinic"]],
["transport",["transport","rail","fleet","logistics","road transport"]],
["maritime",["port","maritime","shipping","harbour","harbor"]],
["manufacturing",["manufacturing","factory","industrial","production"]],
["mining",["mining","quarry","mineral"]],
["telecoms",["telecom","broadband","fibre","fiber","5g"]],
["education",["school","university","education","training"]],
["professional_services",["consulting","advisory","professional services"]],
["hospitality",["hotel","tourism","hospitality"]],
["public_sector",["government","municipal","public works"]]
];
const s=(v:any):string=>typeof v==="string"?v:typeof v==="number"?String(v):Array.isArray(v)?v.map(s).filter(Boolean).join("; "):v&&typeof v==="object"?Object.values(v).map(s).filter(Boolean).join("; "):"";
const pick=(o:any,keys:string[])=>{for(const k of keys){const v=o?.[k];if(v!==undefined&&v!==null&&v!=="")return v;}return null;};
const classify=(v:string)=>{const t=v.toLowerCase();let best={sector:"public_sector",hits:[] as string[]};for(const [sector,words] of sectors){const hits=words.filter(w=>t.includes(w));if(hits.length>best.hits.length)best={sector,hits};}return best;};
const arrayFrom=(payload:any):any[]=>{if(Array.isArray(payload))return payload;for(const k of ["data","projects","results","records","items"]){if(Array.isArray(payload?.[k]))return payload[k];}if(Array.isArray(payload?.data?.projects))return payload.data.projects;return [];};
const numeric=(v:any)=>{if(typeof v==="number"&&Number.isFinite(v)&&v>=0)return v;if(typeof v==="string"){const n=Number(v.replace(/[^0-9.]/g,""));if(Number.isFinite(n)&&n>=0)return n;}return null;};
async function sha(v:string){const b=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(v));return Array.from(new Uint8Array(b)).map(x=>x.toString(16).padStart(2,"0")).join("");}
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return json({error:"POST required."},405);
 if(req.headers.get("origin")!==ORIGIN)return json({error:"Origin not allowed."},403);
 const auth=req.headers.get("Authorization")??"";
 if(!auth.startsWith("Bearer "))return json({error:"Sign in to Velora first."},401);
 const url=Deno.env.get("SUPABASE_URL"),key=_publishable??Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
 if(!url||!key)return json({error:"Supabase public environment configuration missing."},503);
 const db=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:auth}}});
 try{
  const {data:user,error:userErr}=await db.auth.getUser(auth.slice(7));if(userErr||!user)return json({error:"Session could not be authenticated."},401);
  const {data:members,error:memberErr}=await db.from("organization_members").select("organization_id,organizations(name)").eq("user_id",user.user.id).order("created_at",{ascending:true});
  if(memberErr)throw memberErr;if(!members?.length)return json({error:"No organisation membership found."},403);
  const m=members.find((x:any)=>String(x.organizations?.name??"").trim()==="VELORA INTELLIGENCE")??members[0];
  const serviceRoleKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!serviceRoleKey)return json({error:"Trusted source-registry writer is unavailable."},503);
  const registryDb=createClient(url,serviceRoleKey,{auth:{persistSession:false,autoRefreshToken:false}});
  const body=await req.json().catch(()=>({}));const maxPages=Math.max(1,Math.min(5,Number(body.pages)||2));const now=new Date().toISOString();
  const all:any[]=[];let pagesFetched=0;let endpointMeta:any=null;
  for(let page=0;page<maxPages;page++){
   const endpoint=new URL(API);endpoint.searchParams.set("limit","200");endpoint.searchParams.set("offset",String(page*200));
   const response=await fetch(endpoint,{headers:{"Accept":"application/json","User-Agent":"VeloraOpenDataImporter/1.0"},signal:AbortSignal.timeout(25000)});
   const raw=await response.text();if(!response.ok)throw new Error("KADPPA API HTTP "+response.status+": "+raw.slice(0,400));
   let payload:any;try{payload=JSON.parse(raw);}catch{throw new Error("KADPPA API returned non-JSON content.");}
   const records=arrayFrom(payload);if(!records.length){endpointMeta={topLevelKeys:Object.keys(payload??{}),sampleShape:"No array found in data/projects/results/records/items"};break;}
   all.push(...records);pagesFetched++;endpointMeta={topLevelKeys:Object.keys(payload??{}),meta:payload?.meta??null};
   if(records.length<200)break;
  }
  const rows:any[]=[];let skipped=0;
  for(const item of all){
   const id=s(pick(item,["id","projectId","project_id","ocid","identifier"])).trim();
   const title=s(pick(item,["title","projectTitle","project_title","name","description"])).trim();
   if(!id||!title){skipped++;continue;}
   const summary=s(pick(item,["description","summary","projectDescription","project_description"]));
   const sectorText=s(pick(item,["sector","projectSector","project_sector","classification"]));
   const country=s(pick(item,["country","countryName","country_name"]))||"Nigeria";
   const authority=s(pick(item,["publicAuthority","public_authority","procuringEntity","procuring_entity","buyer","agency"]));
   const state=s(pick(item,["state","region","location","projectLocation","project_location"]));
   const budgetValue=numeric(pick(item,["totalProjectCost","total_project_cost","projectBudget","project_budget","budget","estimatedValue","estimated_value"]));
   const currency=s(pick(item,["currency","budgetCurrency","budget_currency"])).toUpperCase();
   const link=s(pick(item,["url","uri","link","projectUrl","project_url"]));
   const safeLink=/^https:\/\//i.test(link)?link:PORTAL;
   const detail=[ "Project ID: "+id,"Title: "+title,summary?"Description: "+summary:null,authority?"Public authority: "+authority:null,country?"Country: "+country:null,state?"Location: "+state:null,sectorText?"Published sector: "+sectorText:null,budgetValue!==null?"Published budget/cost: "+budgetValue+(currency?" "+currency:""):null ].filter(Boolean).join(" | ").slice(0,2800);
   const cls=classify([title,summary,sectorText,state].join(" "));
   rows.push({organization_id:m.organization_id,created_by:user.user.id,sector:cls.sector,opportunity_type:"Public infrastructure project / procurement intelligence",title:title.slice(0,240),buyer_or_counterparty:authority||null,country,region:state||null,description:detail,source_name:SOURCE,source_url:safeLink,evidence_excerpt:detail,evidence_captured_at:now,source_record_id:id,estimated_value:budgetValue,currency:/^[A-Z]{3}$/.test(currency)?currency:null,status:"new",eligibility_status:"unknown",match_score:0,match_explanation:{method:"KADPPA OC4IDS public project record; keyword sector classification only",sector_keyword_hits:cls.hits,published_sector:sectorText||null,eligibility_verified:false,review_required:true,source_project_id:id},duplicate_key:"KADPPA:"+id,source_verified:false,next_action:"Open the original project record. Confirm procurement stage, live tender status, funding, award status, eligibility and deadlines before contacting any buyer or supplier."});
  }
  if(all.length){
   const {error:regErr}=await registryDb.from("sector_source_registry").upsert({organization_id:m.organization_id,created_by:user.user.id,sector:"construction",source_name:SOURCE,source_type:"official_api",source_url:API,access_mode:"public_no_key",terms_url:PORTAL,enabled:true,health_status:"healthy",last_checked_at:now,last_success_at:now,last_error:null,notes:"Public Kaduna State OC4IDS infrastructure export. Imported project records are discovery leads only; stage, tender status, award status and supplier eligibility require original-record review."},{onConflict:"organization_id,source_name,source_url"});
   if(regErr)throw regErr;
  }
  let saved=0;for(let i=0;i<rows.length;i+=50){const {data,error}=await db.from("sector_opportunities").upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");if(error)throw error;saved+=(data??[]).length;}
  return json({ok:true,source:SOURCE,pages_fetched:pagesFetched,records_received:all.length,valid_records:rows.length,skipped_unrecognised:skipped,new_records_saved:saved,duplicates_or_existing:Math.max(0,rows.length-saved),sample_shape:endpointMeta,note:"Public infrastructure project records are not necessarily open tenders or supplier opportunities. Verify each record and its current procurement stage before pursuit."});
 }catch(e){return json({error:e instanceof Error?e.message:"KADPPA import failed."},502);}
});