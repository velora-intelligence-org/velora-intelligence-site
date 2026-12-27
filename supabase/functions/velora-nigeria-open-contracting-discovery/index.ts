import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";
const ORG="fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCES=[
 {name:"Taraba State e-Procurement OCDS 2026 Release Package",url:"https://procurement.tarabastate.gov.ng/api/ocds/packages/2026",terms:"https://procurement.tarabastate.gov.ng/open-data/publication-policy",kind:"ocds",sector:"public_sector"},
 {name:"Kaduna State KADPPA OC4IDS Infrastructure Projects",url:"https://kadppa-backend-972168318932.us-central1.run.app/api/v1/exports/oc4ids",terms:"https://ipdata.kdsg.gov.ng/public/open-data",kind:"oc4ids",sector:"construction"}
];
function txt(v:unknown):string{if(v==null)return"";if(typeof v==="string"||typeof v==="number")return String(v);if(Array.isArray(v))return v.map(txt).filter(Boolean).join("; ");if(typeof v==="object")return Object.values(v).map(txt).filter(Boolean).join("; ");return"";}
function get(o:Record<string,unknown>,ks:string[]){for(const k of ks)if(o[k]!=null&&o[k]!=="")return o[k];return null;}
function iso(v:unknown):string|null{const s=txt(v);if(!s)return null;const d=new Date(s);return Number.isNaN(d.getTime())?null:d.toISOString();}
function arr(p:unknown,k:string):Record<string,unknown>[] {if(Array.isArray(p))return p as Record<string,unknown>[];if(!p||typeof p!=="object")return[];const o=p as Record<string,unknown>;const v=o[k];return Array.isArray(v)?v as Record<string,unknown>[]:[];}
function classify(s:string){const t=s.toLowerCase();const groups:[string,string[]][]=[["energy",["oil","gas","power","energy","solar"]],["transport",["transport","rail","road","logistics"]],["healthcare",["health","hospital","medical"]],["education",["school","education","university"]],["agriculture",["farm","agriculture","irrigation"]],["technology",["software","digital","ict","computer"]],["manufacturing",["factory","manufacturing","machinery"]],["maritime",["port","shipping","maritime"]],["aviation",["airport","aviation","aircraft"]],["mining",["mining","quarry","mineral"]],["telecoms",["telecom","broadband","fiber"]],["finance",["finance","banking","insurance"]],["hospitality",["hotel","tourism","catering"]],["real_estate",["housing","property","real estate"]],["professional_services",["consulting","audit","advisory"]],["construction",["construction","infrastructure","building","project"]]];let best={sector:"public_sector",hits:[] as string[]};for(const [s,ws] of groups){const hits=ws.filter(w=>t.includes(w));if(hits.length>best.hits.length)best={sector:s,hits};}return best;}
export default {fetch:withSupabase({auth:"secret:velora_scheduler"},async(req,ctx)=>{
 if(req.method!=="POST")return Response.json({error:"POST required"},{status:405});
 const db=ctx.supabaseAdmin,results=[];const now=new Date().toISOString();
 for(const s of SOURCES){let runId:string|null=null;try{
  const requiredFields=s.kind==="oc4ids"
   ? ["title","description","source_url","publication_date","status","buyer","classification","estimated_value","currency"]
   : ["title","description","source_url","publication_date","deadline","status","buyer","classification","estimated_value","currency"];
  const registryId=await assertScheduledSourceAllowed(db,ORG,s.name,s.url,requiredFields);
  const {data:run,error:re}=await db.from("sector_source_runs").insert({organization_id:ORG,source_registry_id:registryId,source_name:s.name,importer_key:"nigeria_open_contracting",trigger_type:"scheduled",status:"running",idempotency_key:crypto.randomUUID(),attempt_number:1,started_at:now}).select("id").single();if(re)throw re;runId=run.id;
  let all:Record<string,unknown>[]=[];
  if(s.kind==="oc4ids"){for(let offset=0;offset<2000;offset+=200){const u=new URL(s.url);u.searchParams.set("limit","200");u.searchParams.set("offset",String(offset));const r=await fetch(u,{headers:{Accept:"application/json"},signal:AbortSignal.timeout(45000)});const raw=await r.text();if(!r.ok)throw new Error("HTTP "+r.status+" "+raw.slice(0,300));const p=JSON.parse(raw);const batch=arr(p,"projects");all.push(...batch);const meta=(p.meta||{}) as Record<string,unknown>;if(batch.length<200||!meta.next)break;}}
  else{const r=await fetch(s.url,{headers:{Accept:"application/json"},signal:AbortSignal.timeout(60000)});const raw=await r.text();if(!r.ok)throw new Error("HTTP "+r.status+" "+raw.slice(0,300));all=arr(JSON.parse(raw),"releases");}
  if(!all.length)throw new Error("Publisher returned no releases/projects");
  const rows=[];let rejected=0;
  for(const x of all){
   const isK=s.kind==="oc4ids";
   const tender=(x.tender&&typeof x.tender==="object"?x.tender:{}) as Record<string,unknown>;
   const authority=(x.publicAuthority&&typeof x.publicAuthority==="object"?x.publicAuthority:{}) as Record<string,unknown>;
   const buyer=(x.buyer&&typeof x.buyer==="object"?x.buyer:{}) as Record<string,unknown>;
   const title=isK?txt(get(x,["title","name"])):txt(get(tender,["title","description"]));
   const id=txt(get(x,["ocid","id","project_id"]))||txt(get(tender,["id"]));
   if(!title||!id){rejected++;continue;}
   const buyerName=isK?txt(get(authority,["name"]))||txt((Array.isArray(x.parties)?(x.parties as Record<string,unknown>[]).find(y=>Array.isArray(y.roles)&&(y.roles as string[]).includes("publicAuthority"))?.name:null)):txt(get(buyer,["name"]));
   const description=isK?txt(get(x,["description"])):txt(get(tender,["description"]));
   const tenderPeriod=(tender.tenderPeriod&&typeof tender.tenderPeriod==="object"?tender.tenderPeriod:{}) as Record<string,unknown>;
   const deadline=isK?null:iso(get(tenderPeriod,["endDate"]));
   const published=iso(isK?get(x,["updated"]):get(x,["date"]));
   const stage=isK?txt(get(x,["status","type"])):txt(get(tender,["status"]));
   const sectorHint=isK?txt(get(x,["sector","type"])):txt(get(tender,["mainProcurementCategory"]));
   const c=classify(title+" "+description+" "+sectorHint);
   const tarabaOpen=!isK&&stage.toLowerCase()==="active"&&!!deadline&&deadline>now;
   const budget=isK?(x.budget&&typeof x.budget==="object"?(x.budget as Record<string,unknown>).amount:null):(tender.value&&typeof tender.value==="object"?(tender.value as Record<string,unknown>):null);
   const amount=budget&&typeof budget==="object"?Number((budget as Record<string,unknown>).amount):NaN;
   const currency=budget&&typeof budget==="object"?txt((budget as Record<string,unknown>).currency):"";
   const link=s.url;
   const evidence=["Record ID: "+id,"Country: Nigeria",buyerName?"Buyer/authority: "+buyerName:null,"Published/updated: "+(published||"not stated"),deadline?"Tender closing: "+deadline:null,"Stage/status: "+(stage||"not stated"),"Sector metadata: "+(sectorHint||"not stated"),"Dataset: "+s.url,"Original publisher record reference: "+id].filter(Boolean).join(" | ").slice(0,4000);
   rows.push({organization_id:ORG,sector:c.sector,opportunity_type:isK?"Infrastructure project intelligence lead":"Public procurement tender/contract record",title:title.slice(0,240),buyer_or_counterparty:buyerName||null,country:"Nigeria",description:(description||title).slice(0,5000),published_at:published,deadline_at:deadline,estimated_value:Number.isFinite(amount)&&amount>0?amount:null,currency:currency||null,source_name:s.name,source_url:link,evidence_excerpt:evidence,evidence_captured_at:now,source_record_id:id,status:isK?(stage.toLowerCase().includes("complet")?"expired":"screening"):(tarabaOpen?"new":["complete","completed","cancelled","canceled","unsuccessful","withdrawn","awarded"].includes(stage.toLowerCase())?"expired":"screening"),eligibility_status:"unknown",match_score:0,match_explanation:{method:isK?"KADPPA OC4IDS project record":"Taraba State OCDS 2026 release package",sector_keyword_hits:c.hits,publisher_stage:stage,sector_metadata:sectorHint,is_open_tender_candidate:tarabaOpen,source_verified:false,eligibility_verified:false,warning:isK?"Project database includes active, planning, delayed and completed projects; not a live tender list.":"Only active tenders with a valid future closing date are classified as new opportunities; completed/awarded/closed records are expired and other non-qualifying records remain in screening."},duplicate_key:(isK?"KADPPA:":"TARABA:")+id,source_verified:false,next_action:isK?"Check current project status and identify upcoming supplier, subcontractor, materials, transport and service needs with the responsible authority; this record is not proof of an open tender.":(tarabaOpen?"Open the official tender record and verify eligibility, documents, amendments and submission route before pursuing.":"Not qualified as a live bid: confirm the procurement stage and source record before any pursuit.")});
  }
  const license=s.kind==="ocds"?"Open Data Commons PDDL 1.0":"CC BY 4.0 (CoST Data Registry); attribute Kaduna State/KADPPA and CoST/IPDATA";

  let inserted=0;for(let i=0;i<rows.length;i+=50){const {data,error}=await db.from("sector_opportunities").upsert(rows.slice(i,i+50),{onConflict:"organization_id,duplicate_key",ignoreDuplicates:true}).select("id");if(error)throw error;inserted+=data?.length??0;}
  await db.from("sector_source_runs").update({status:"succeeded",fetched_count:all.length,candidate_count:rows.length,inserted_count:inserted,duplicate_count:rows.length-inserted,rejected_count:rejected,completed_at:new Date().toISOString(),result_summary:{records_received:all.length,candidates:rows.length,license,stage_warning:"OCDS records include multiple procurement stages; OC4IDS contains project leads, not bid notices."}}).eq("id",runId);
  results.push({source:s.name,records:all.length,candidates:rows.length,inserted,duplicates:rows.length-inserted,rejected});
 }catch(e){const msg=e instanceof Error?e.message:JSON.stringify(e);if(runId)await db.from("sector_source_runs").update({status:"failed",error_count:1,error_summary:msg.slice(0,1000),completed_at:new Date().toISOString()}).eq("id",runId);results.push({source:s.name,error:msg});}}
 return Response.json({ok:results.some(x=>"inserted"in x),results});
})};
