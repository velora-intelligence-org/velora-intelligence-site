import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const origins = new Set(["https://odorhenry002.github.io","https://velora-intelligence-site.netlify.app","https://velora-intelligence-site.vercel.app","chrome-extension://ddpfghmbngclefjkmgfbpbogjmoipceg"]);
const headers = (origin:string) => ({
  "Access-Control-Allow-Origin": origins.has(origin) ? origin : "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
  "Vary": "Origin"
});
const json = (body:unknown,status=200,origin="") => new Response(JSON.stringify(body),{status,headers:headers(origin)});
const env=(k:string)=>Deno.env.get(k)||"";

Deno.serve(async(req:Request)=>{
  const origin=req.headers.get("Origin")||"";
  if(req.method==="OPTIONS") return new Response("ok",{headers:headers(origin)});
  if(req.method!=="POST") return json({error:"POST required"},405,origin);
  if(origin&&!origins.has(origin)) return json({error:"Origin not allowed"},403,origin);
  const auth=req.headers.get("Authorization")||"";
  if(!auth.startsWith("Bearer ")) return json({error:"Sign in is required."},401,origin);
  const url=env("SUPABASE_URL"), key=env("SUPABASE_ANON_KEY")||env("SUPABASE_PUBLISHABLE_KEY");
  if(!url||!key) return json({error:"Browser execution service is not configured."},503,origin);
  const db=createClient(url,key,{global:{headers:{Authorization:auth}},auth:{persistSession:false,autoRefreshToken:false}});
  const {data:who,error:whoErr}=await db.auth.getUser();
  if(whoErr||!who.user) return json({error:"Session expired. Sign in again."},401,origin);
  let body:any; try{body=await req.json();}catch{return json({error:"Valid JSON is required."},400,origin);}
  const action=String(body.action||"claim");
  const workerId=String(body.worker_id||"").slice(0,120);
  if(workerId.length<8) return json({error:"A stable worker_id is required."},400,origin);

  if(action==="register_worker"){
    const workerVersion=String(body.agent_version||"0.6.1").slice(0,40);
    const now=new Date().toISOString();
    const {data:presence,error:presenceError}=await db.from("velora_desktop_agent_status").upsert({user_id:who.user.id,worker_id:workerId,agent_version:workerVersion,state:"online",last_seen_at:now,last_error:null,updated_at:now},{onConflict:"user_id"}).select("user_id,worker_id,agent_version,state,pause_requested,last_seen_at").single();
    if(presenceError)return json({error:presenceError.message},403,origin);
    return json({ok:true,worker:presence},200,origin);
  }

  if(action==="claim"){
    const {data:workerState}=await db.from("velora_desktop_agent_status").select("pause_requested").eq("user_id",who.user.id).maybeSingle();
    if(workerState?.pause_requested===true)return json({ok:true,claimed:false,message:"Browser worker is paused in the Velora control centre."},200,origin);
    const {data:jobs,error}=await db.rpc("velora_claim_browser_application_tasks",{p_worker_id:workerId,p_limit:1});
    if(error) return json({error:error.message||"Could not claim application work."},error.code==="42501"?403:500,origin);
    if(!jobs?.length) return json({ok:true,claimed:false,message:"No eligible, verified application routes are ready in the queue."},200,origin);
    const job=jobs[0];
    const ref=(job.input_refs||[]).find((x:any)=>x.entity_type==="job_application");
    if(!ref?.entity_id) return json({error:"Claimed task has no application reference; task must be inspected."},500,origin);
    const {data:app,error:appErr}=await db.from("job_applications")
      .select("id,organization_id,role_title,verified_submission_url,submission_route_verified,portal_provider,portal_adapter_version,adapter_verified,adapter_verification_evidence")
      .eq("id",ref.entity_id).eq("created_by",who.user.id).maybeSingle();
    if(appErr||!app) return json({error:"Claimed application is unavailable."},404,origin);
    const {data:providerEvidenceActive,error:providerEvidenceError}=await db.rpc("velora_check_provider_attestations",{
      p_subject_type:"job_application",p_subject_id:app.id,p_organization_id:app.organization_id,
      p_owner_id:who.user.id,p_provider_key:app.portal_provider,p_exact_url:app.verified_submission_url,
      p_require_permission:true
    });
    if(providerEvidenceError||providerEvidenceActive!==true){
      const {error:blockError}=await db.rpc("velora_report_browser_application_task",{
        p_job_id:job.id,p_worker_id:workerId,p_outcome:"blocked",
        p_report:{reason:"Append-only provider attestations are missing, expired, mismatched or revoked. No private documents were released.",stage:"append_only_provider_attestation_revalidation"}
      });
      if(blockError)return json({error:"Provider attestation revalidation failed and the lease could not be safely released.",job_id:job.id,lease_released:false},500,origin);
      return json({error:"Application is blocked: append-only provider attestations are not currently valid.",job_id:job.id,lease_released:true},409,origin);
    }
    if(app.submission_route_verified!==true || !String(app.verified_submission_url||"").startsWith("https://")){
      await db.rpc("velora_report_browser_application_task",{
        p_job_id:job.id,p_worker_id:workerId,p_outcome:"blocked",
        p_report:{reason:"No verified official HTTPS submission route is recorded. Do not open or submit to a guessed URL.",stage:"route_verification"}
      });
      return json({error:"Application is blocked until its official HTTPS submission route is verified.",job_id:job.id,lease_released:true},409,origin);
    }
    const packageResponse=await fetch(url+"/functions/v1/velora-browser-application-package",{
      method:"POST",headers:{"Content-Type":"application/json","Authorization":auth,"apikey":key},
      body:JSON.stringify({organization_id:app.organization_id,application_id:app.id})
    });
    const applicationPackage=await packageResponse.json().catch(()=>({error:"Package generation failed."}));
    if(!packageResponse.ok) {
      await db.rpc("velora_report_browser_application_task",{
        p_job_id:job.id,p_worker_id:workerId,p_outcome:"blocked",
        p_report:{reason:applicationPackage.error||"Application package generation failed.",stage:"package_generation"}
      });
      return json({error:applicationPackage.error||"Could not build the tailored application package.",job_id:job.id,lease_released:true},packageResponse.status,origin);
    }
    applicationPackage.sourceUrl=app.verified_submission_url;
    applicationPackage.targetHost=new URL(app.verified_submission_url).hostname.toLowerCase();
    applicationPackage.portalProvider=app.portal_provider||"generic";
    applicationPackage.portalAdapterVersion=app.portal_adapter_version||"";
    const {data:profile}=await db.from("application_profiles")
      .select("auto_submit_enabled,require_approval_for_portal")
      .eq("user_id",who.user.id).maybeSingle();
    const evidence=app.adapter_verification_evidence&&typeof app.adapter_verification_evidence==="object"?app.adapter_verification_evidence:{};
    const permission=evidence.automation_permission&&typeof evidence.automation_permission==="object"?evidence.automation_permission:{};
    const now=Date.now();
    const freshEvidence=(value:unknown)=>{
      const timestamp=typeof value==="string"?Date.parse(value):NaN;
      return Number.isFinite(timestamp)&&timestamp<=now&&timestamp>=now-30*24*60*60*1000;
    };
    const providerKey=String(app.portal_provider||"").trim().toLowerCase();
    const exactProvider=providerKey.length>0&&providerKey!=="generic"&&
      String(evidence.provider_key||"").trim().toLowerCase()===providerKey&&
      String(permission.provider_key||"").trim().toLowerCase()===providerKey;
    const exactRoute=String(evidence.tested_submission_url||"")===String(app.verified_submission_url||"")&&
      String(permission.verified_submission_url||"")===String(app.verified_submission_url||"");
    const termsUrl=(()=>{try{const u=new URL(String(permission.terms_url||""));return u.protocol==="https:"&&!u.username&&!u.password;}catch{return false;}})();
    const permissionIsExplicit=permission.status==="permitted"&&exactProvider&&exactRoute&&termsUrl&&
      freshEvidence(permission.checked_at)&&
      String(permission.permission_basis||"").trim().length>=30&&
      (permission.explicit_vendor_approval===true||String(permission.terms_clause||"").trim().length>=20);
    const adapterPassed=app.adapter_verified===true&&evidence.adapter_test_result==="passed"&&
      exactProvider&&exactRoute&&freshEvidence(evidence.adapter_tested_at);
    const authorizationStillValid=permissionIsExplicit&&adapterPassed;
    if(!authorizationStillValid){
      const {error:blockError}=await db.rpc("velora_report_browser_application_task",{
        p_job_id:job.id,p_worker_id:workerId,p_outcome:"blocked",
        p_report:{reason:"Provider authorization or adapter evidence failed the post-claim revalidation. No portal interaction was started.",stage:"provider_authorization_revalidation"}
      });
      if(blockError)return json({error:"Provider authorization failed revalidation and the task lease could not be released safely.",job_id:job.id,lease_released:false,detail:blockError.message},500,origin);
      return json({error:"Provider authorization is no longer valid. The task was blocked before portal interaction.",job_id:job.id,lease_released:true},409,origin);
    }
    applicationPackage.autoSubmitAllowed=Boolean(profile?.auto_submit_enabled===true&&
      profile?.require_approval_for_portal===false&&authorizationStillValid);
    applicationPackage.autoSubmitPermission=applicationPackage.autoSubmitAllowed?{
      terms_url:permission.terms_url,checked_at:permission.checked_at,
      permission_basis:permission.permission_basis,adapter_tested_at:evidence.adapter_tested_at,
      provider_key:providerKey,verified_submission_url:app.verified_submission_url
    }:null;
    applicationPackage.routeMode=applicationPackage.autoSubmitAllowed?"permitted_auto_submit":"fill_and_human_review";
    // Revalidate once more at the outermost response boundary. The package
    // function already checks after file assembly; this closes the handoff gap.
    const {data:finalEvidenceActive,error:finalEvidenceError}=await db.rpc("velora_check_provider_attestations",{
      p_subject_type:"job_application",p_subject_id:app.id,p_organization_id:app.organization_id,
      p_owner_id:who.user.id,p_provider_key:app.portal_provider,p_exact_url:app.verified_submission_url,
      p_require_permission:true
    });
    if(finalEvidenceError||finalEvidenceActive!==true){
      const {error:blockError}=await db.rpc("velora_report_browser_application_task",{
        p_job_id:job.id,p_worker_id:workerId,p_outcome:"blocked",
        p_report:{reason:"Append-only provider evidence changed before the final browser handoff response. No package was released.",stage:"final_document_release_revalidation"}
      });
      if(blockError)return json({error:"Final provider attestation check failed and the task lease could not be safely released.",job_id:job.id,lease_released:false},500,origin);
      return json({error:"Application package release was cancelled because provider attestations changed during handoff.",job_id:job.id,lease_released:true},409,origin);
    }
    return json({ok:true,claimed:true,job_id:job.id,worker_id:workerId,application_id:app.id,package:applicationPackage,
      instructions:"Open only the verified official URL. Grant optional site permission when prompted. Velora may fill supported fields; CAPTCHA, MFA, legal declarations, signatures, identity checks, fees and unknown questions remain human checkpoints. Programmatic submission is possible only when the portal explicitly permits automation and its adapter has passed verification; otherwise use the human submission workflow."},200,origin);
  }

  if(action==="heartbeat"){
    const {data,error}=await db.rpc("velora_heartbeat_browser_application_task",{p_job_id:body.job_id,p_worker_id:workerId});
    if(error) return json({error:error.message},403,origin);
    return json({ok:true,data},200,origin);
  }
  if(action==="report"){
    const allowed=["filled","blocked","submission_unknown","receipt_detected"];
    const outcome=String(body.outcome||"");
    if(!allowed.includes(outcome)) return json({error:"Unsupported report outcome."},400,origin);
    const report=body.report&&typeof body.report==="object"?body.report:{};
    if(outcome==="receipt_detected"){
      const phrase=String(report.confirmation_phrase||"");
      const confirmed=/application (?:was )?submitted successfully|thank you for applying|your application has been received|submission (?:was )?received|successfully submitted|we have received your application/i.test(phrase);
      let receiptUrl;
      try{receiptUrl=new URL(String(report.confirmation_url||""));}catch{}
      if(!confirmed||!receiptUrl||receiptUrl.protocol!=="https:"){
        return json({error:"Receipt evidence must include an HTTPS confirmation page and a recognized portal success message."},400,origin);
      }
      const {data:job}=await db.from("automation_jobs").select("input_refs,organization_id,locked_by,status,task_family")
        .eq("id",body.job_id).eq("locked_by",workerId).eq("status","running").eq("task_family","application_submission").maybeSingle();
      if(!job) return json({error:"Active queue task not found for receipt validation."},403,origin);
      const appRef=(job.input_refs||[]).find((x:any)=>x.entity_type==="job_application");
      const {data:app}=appRef?.entity_id?await db.from("job_applications").select("verified_submission_url")
        .eq("id",appRef.entity_id).eq("organization_id",job.organization_id).eq("created_by",who.user.id).maybeSingle():{data:null};
      let portalHost="";
      try{portalHost=new URL(String(app?.verified_submission_url||"")).hostname.toLowerCase();}catch{}
      const receiptHost=receiptUrl.hostname.toLowerCase();
      if(!portalHost||!(receiptHost===portalHost||receiptHost.endsWith("."+portalHost))){
        return json({error:"Receipt URL must be on the verified official portal host."},400,origin);
      }
    }
    const {data,error}=await db.rpc("velora_report_browser_application_task",{
      p_job_id:body.job_id,p_worker_id:workerId,p_report:report,p_outcome:outcome
    });
    if(error) return json({error:error.message},403,origin);
    return json({ok:true,data},200,origin);
  }
  return json({error:"Unsupported action."},400,origin);
});
