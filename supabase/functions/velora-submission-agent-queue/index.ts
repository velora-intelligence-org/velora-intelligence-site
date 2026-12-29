import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const allowedOrigins=new Set(["https://odorhenry002.github.io","https://velora-intelligence-site.netlify.app","https://velora-intelligence-site.vercel.app"]);
const cors=(origin:string)=>({"Access-Control-Allow-Origin":allowedOrigins.has(origin)?origin:"https://odorhenry002.github.io","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Content-Type":"application/json","Vary":"Origin"});
const reply=(data:unknown,status=200,origin="")=>new Response(JSON.stringify(data),{status,headers:cors(origin)});
const env=(key:string)=>Deno.env.get(key)||"";
const b64=(bytes:Uint8Array)=>{let out="";for(let i=0;i<bytes.length;i+=0x8000)out+=String.fromCharCode(...bytes.subarray(i,i+0x8000));return btoa(out);};

Deno.serve(async(req:Request)=>{
 const origin=req.headers.get("Origin")||"";
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors(origin)});
 if(req.method!=="POST")return reply({error:"POST required"},405,origin);
 if(origin&&!allowedOrigins.has(origin))return reply({error:"Origin not allowed"},403,origin);
 const auth=req.headers.get("Authorization")||"";
 if(!auth.startsWith("Bearer "))return reply({error:"Sign-in required"},401,origin);
 const url=env("SUPABASE_URL"),key=env("SUPABASE_ANON_KEY")||env("SUPABASE_PUBLISHABLE_KEY");
 if(!url||!key)return reply({error:"Submission agent is not configured"},503,origin);
 const db=createClient(url,key,{global:{headers:{Authorization:auth}},auth:{persistSession:false,autoRefreshToken:false}});
 const {data:who,error:authError}=await db.auth.getUser();
 if(authError||!who.user)return reply({error:"Session expired. Sign in again."},401,origin);
 let body:any;try{body=await req.json();}catch{return reply({error:"Valid JSON is required"},400,origin);}
 const action=String(body.action||"sync"),worker=String(body.worker_id||"").slice(0,120);
 if(action==="sync"){
  const {data,error}=await db.rpc("velora_sync_submission_cases");
  if(error)return reply({error:error.message},400,origin);
  const {data:docs,error:docError}=await db.rpc("velora_sync_submission_case_documents");
  if(docError)return reply({error:docError.message},400,origin);
  return reply({ok:true,sync:data,document_links_updated:docs},200,origin);
 }
 if(action==="claim"){
  if(worker.length<8)return reply({error:"A stable worker_id is required"},400,origin);
  const {data:jobs,error}=await db.rpc("velora_claim_submission_tasks",{p_worker_id:worker,p_limit:1});
  if(error)return reply({error:error.message},error.code==="42501"?403:500,origin);
  if(!jobs?.length)return reply({ok:true,claimed:false,message:"No ready, verified grant, tender, freelance or supplier route is queued."},200,origin);
  const job=jobs[0],ref=(job.input_refs||[]).find((x:any)=>x.entity_type==="submission_case");
  if(!ref?.entity_id)return reply({error:"Claimed task has no normalized case reference",job_id:job.id},500,origin);
  const {data:c,error:caseError}=await db.from("velora_submission_cases").select("*").eq("id",ref.entity_id).eq("created_by",who.user.id).maybeSingle();
  if(caseError||!c)return reply({error:"Submission case is unavailable"},404,origin);
  // Re-check append-only route and adapter provenance immediately before
  // releasing private documents to the submission browser worker.
  const {data:providerEvidenceActive,error:providerEvidenceError}=await db.rpc("velora_check_provider_attestations",{
   p_subject_type:"submission_case",p_subject_id:c.id,p_organization_id:c.organization_id,
   p_owner_id:who.user.id,p_provider_key:c.portal_provider,p_exact_url:c.verified_submission_url,
   p_require_permission:false
  });
  if(providerEvidenceError||providerEvidenceActive!==true){
   const {error:blockError}=await db.rpc("velora_report_submission_task",{
    p_job_id:job.id,p_worker_id:worker,p_outcome:"blocked",
    p_report:{reason:"Append-only route or adapter attestations are missing, expired, mismatched or revoked. No private documents were released.",stage:"append_only_provider_attestation_revalidation"}
   });
   if(blockError)return reply({error:"Provider attestation revalidation failed and the lease could not be safely released.",job_id:job.id,lease_released:false},500,origin);
   return reply({error:"Submission case is blocked: append-only route and adapter attestations are not currently valid.",job_id:job.id,lease_released:true},409,origin);
  }
  const {data:profile}=await db.from("application_profiles")
   .select("full_name,email,phone,location").eq("user_id",who.user.id).maybeSingle();
  const ids=[...(c.cv_document_id?[c.cv_document_id]:[]),...(c.supporting_document_ids||[])].filter((x:string,i:number,a:string[])=>a.indexOf(x)===i).slice(0,5);
  let docs:any[]=[];
  if(ids.length){
   const {data:rows,error:rowsError}=await db.from("application_documents").select("id,user_id,document_type,title,storage_path,mime_type,file_size_bytes").in("id",ids).eq("user_id",who.user.id);
   if(rowsError||!rows||rows.length!==ids.length)return reply({error:"One or more linked documents are unavailable or not owned by this account"},403,origin);
   let total=0;
   for(const d of rows){
    if(Number(d.file_size_bytes||0)>3*1024*1024)return reply({error:"A linked document exceeds the 3 MB browser attachment limit"},413,origin);
    const {data:blob,error:downloadError}=await db.storage.from("velora-private-applications").download(d.storage_path);
    if(downloadError||!blob)return reply({error:"Could not read a linked document from the private vault"},500,origin);
    const bytes=new Uint8Array(await blob.arrayBuffer());total+=bytes.length;
    if(total>2.5*1024*1024)return reply({error:"Combined document size exceeds the browser transfer limit"},413,origin);
    docs.push({documentType:d.document_type,title:d.title,fileName:String(d.storage_path).split("/").pop()||"supporting-document",mimeType:d.mime_type||blob.type||"application/octet-stream",base64:b64(bytes),isCv:d.id===c.cv_document_id});
   }
  }
  const cv=docs.find(d=>d.isCv);
  const support=docs.filter(d=>!d.isCv).map(({isCv,...d})=>d);
  const pkg={
   applicationId:c.id,submissionCaseId:c.id,applicationType:c.application_type,roleTitle:c.title,organisation:c.counterparty||"",
   sourceUrl:c.verified_submission_url,targetHost:new URL(c.verified_submission_url).hostname,
   fullName:profile?.full_name||who.user.user_metadata?.full_name||"",email:profile?.email||who.user.email||"",phone:profile?.phone||"",location:profile?.location||"",
   coverLetter:c.cover_letter||"",applicationText:c.narrative||"",cvFileName:cv?.fileName||"",cvMimeType:cv?.mimeType||"",cvBase64:cv?.base64||"",
   supportingDocuments:support,screeningAnswers:(Array.isArray(c.screening_answers)?c.screening_answers:[]).filter((q:any)=>q?.answerStatus==="user_confirmed"&&Array.isArray(q.evidenceRefs)&&q.evidenceRefs.length>0),
   portalProvider:c.portal_provider||"generic",portalAdapterVersion:c.portal_adapter_version||"",adapterVerified:c.adapter_verified===true,
   autoSubmitAllowed:false,routeMode:"fill_and_review",note:"Normalized application package. No submission has been made."
  };
  const {data:releaseStillAuthorized,error:releaseCheckError}=await db.rpc("velora_check_provider_attestations",{
   p_subject_type:"submission_case",p_subject_id:c.id,p_organization_id:c.organization_id,
   p_owner_id:who.user.id,p_provider_key:c.portal_provider,p_exact_url:c.verified_submission_url,
   p_require_permission:false
  });
  if(releaseCheckError||releaseStillAuthorized!==true){
   const {error:blockError}=await db.rpc("velora_report_submission_task",{
    p_job_id:job.id,p_worker_id:worker,p_outcome:"blocked",
    p_report:{reason:"Provider route or adapter attestation was revoked or expired during document preparation; no package was released.",stage:"final_document_release_revalidation"}
   });
   if(blockError)return reply({error:"Final provider attestation check failed and the task lease could not be safely released.",job_id:job.id,lease_released:false},500,origin);
   return reply({error:"Submission document release was cancelled because provider attestations changed during package preparation.",job_id:job.id,lease_released:true},409,origin);
  }
  return reply({ok:true,claimed:true,job_id:job.id,worker_id:worker,package:pkg},200,origin);
 }
 if(action==="heartbeat"){
  const {data,error}=await db.rpc("velora_heartbeat_submission_task",{p_job_id:body.job_id,p_worker_id:worker});
  return error?reply({error:error.message},403,origin):reply(data,200,origin);
 }
 if(action==="report"){
  const {data,error}=await db.rpc("velora_report_submission_task",{p_job_id:body.job_id,p_worker_id:worker,p_outcome:body.outcome,p_report:body.report||{}});
  return error?reply({error:error.message},400,origin):reply(data,200,origin);
 }
 return reply({error:"Unsupported action"},400,origin);
});