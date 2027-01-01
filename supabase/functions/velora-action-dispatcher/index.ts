import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { claimAndSendEmailAction } from "../_shared/outbound-email-safety.ts";
const ALLOWED_ORIGINS = new Set([
 "https://velora-intelligence-site.vercel.app",
 "https://velora-intelligence-org.github.io",
 "https://odorhenry002.github.io",
 "https://velora-intelligence-site.netlify.app"
]);
const cors=(req:Request)=>{
 const headers=new Headers({"Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS","Content-Type":"application/json","Vary":"Origin"});
 const origin=req.headers.get("Origin")||"";
 if(ALLOWED_ORIGINS.has(origin))headers.set("Access-Control-Allow-Origin",origin);
 return headers;
};
const json=(req:Request,status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers:cors(req)});
type DispatcherRuntime = { createClient: typeof createClient; env: (key:string)=>string; fetch: typeof fetch };
const defaultRuntime: DispatcherRuntime = {
 createClient,
 env: (key)=>Deno.env.get(key)||"",
 fetch: (input,init)=>fetch(input,init)
};
const b64url=(v:string)=>btoa(unescape(encodeURIComponent(v))).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/g,"");
function decode64url(v:string){const s=v.replace(/-/g,"+").replace(/_/g,"/");const bin=atob(s+"=".repeat((4-s.length%4)%4));return new TextDecoder().decode(Uint8Array.from(bin,c=>c.charCodeAt(0)));}
async function gmailAccessToken(db:any,organizationId:string,runtime:DispatcherRuntime){const clientId=runtime.env("GOOGLE_CLIENT_ID"),clientSecret=runtime.env("GOOGLE_CLIENT_SECRET"),keyText=runtime.env("GMAIL_TOKEN_ENCRYPTION_KEY");if(!clientId||!clientSecret||!keyText)throw new Error("Google OAuth server configuration is incomplete.");const {data:c,error}=await db.from("velora_gmail_connections").select("*").eq("organization_id",organizationId).eq("email","odorhenry56@gmail.com").eq("connection_status","connected").maybeSingle();if(error||!c)throw new Error("odorhenry56@gmail.com is not connected to this Velora workspace. Use Connect Gmail first.");const raw=Uint8Array.from(atob(keyText),x=>x.charCodeAt(0));if(raw.length!==32)throw new Error("Gmail token encryption key is invalid.");const cryptoKey=await crypto.subtle.importKey("raw",raw,{name:"AES-GCM"},false,["decrypt"]);const clear=await crypto.subtle.decrypt({name:"AES-GCM",iv:Uint8Array.from(atob(c.refresh_token_iv),x=>x.charCodeAt(0))},cryptoKey,Uint8Array.from(atob(c.refresh_token_ciphertext),x=>x.charCodeAt(0)));const refreshToken=new TextDecoder().decode(clear);const r=await runtime.fetch("https://oauth2.googleapis.com/token",{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:new URLSearchParams({client_id:clientId,client_secret:clientSecret,refresh_token:refreshToken,grant_type:"refresh_token"})});const d=await r.json();if(!r.ok||!d.access_token)throw new Error("Gmail token refresh failed. Reconnect the account if necessary.");return {accessToken:d.access_token,email:c.email};}
function headersOf(m:any){const out:Record<string,string>={};for(const h of m.payload?.headers||[])out[String(h.name||"").toLowerCase()]=h.value||"";return out;}
function bodyOf(payload:any):string{const all:any[]=[];const walk=(p:any)=>{if(p?.body?.data)all.push({mime:p.mimeType||"",data:p.body.data});for(const x of p?.parts||[])walk(x);};walk(payload);const part=all.find(x=>x.mime==="text/plain")||all.find(x=>x.mime==="text/html")||all[0];if(!part)return "";const value=decode64url(part.data);return part.mime==="text/html"?value.replace(/<style[\s\S]*?<\/style>/gi," ").replace(/<script[\s\S]*?<\/script>/gi," ").replace(/<[^>]+>/g," ").replace(/\s+/g," ").trim():value;}
export function createActionDispatcherHandler(runtime:DispatcherRuntime=defaultRuntime){
 const env=runtime.env;
 const createClientWithRuntime=runtime.createClient;
 const fetcher=runtime.fetch;
 return async(req:Request)=>{
 if(req.method==="OPTIONS"){const origin=req.headers.get("Origin")||"";if(origin&&!ALLOWED_ORIGINS.has(origin))return new Response("Origin not allowed",{status:403});return new Response("ok",{headers:cors(req)});}
 if(req.method!=="POST")return json(req,405,{error:"POST required"});
 const origin=req.headers.get("Origin")||"";if(origin&&!ALLOWED_ORIGINS.has(origin))return json(req,403,{error:"Origin not allowed"});
 const url=env("SUPABASE_URL"),anon=env("SUPABASE_ANON_KEY"),service=env("SUPABASE_SERVICE_ROLE_KEY");
 if(!url||!anon||!service)return json(req,503,{error:"Backend configuration unavailable"});
 const token=(req.headers.get("Authorization")||"").replace(/^Bearer\s+/i,"");if(!token)return json(req,401,{error:"Sign-in required"});
 const userClient=createClientWithRuntime(url,anon,{global:{headers:{Authorization:`Bearer ${token}`}}});
 const {data:userData,error:userError}=await userClient.auth.getUser(token);if(userError||!userData.user)return json(req,401,{error:"Invalid session"});
 let body:any;try{body=await req.json();}catch{return json(req,400,{error:"Valid JSON required"});}
 const db=createClientWithRuntime(url,service,{auth:{persistSession:false}});

 if(body.mode==="gmail_sync"){
   if(!body.organization_id||!/^[0-9a-f-]{36}$/i.test(body.organization_id))return json(req,400,{error:"Valid organization_id required"});
   const {data:org}=await db.from("organizations").select("id,owner_id").eq("id",body.organization_id).maybeSingle();
   if(!org||org.owner_id!==userData.user.id)return json(req,403,{error:"Workspace owner approval required"});
   let gmail:{accessToken:string,email:string};try{gmail=await gmailAccessToken(db,org.id,runtime);}catch(e){return json(req,503,{error:(e as Error).message});}const access=gmail.accessToken;const sender=gmail.email;
   const {data:threads,error:threadErr}=await db.from("velora_negotiation_threads").select("id,provider_thread_id,subject,counterparty_email").eq("organization_id",org.id).not("provider_thread_id","is",null).limit(50);
   if(threadErr)return json(req,500,{error:"Could not load negotiation threads"});
   let imported=0,checked=0,failures=0;
   for(const t of threads||[]){
     checked++;
     const gr=await fetcher(`https://gmail.googleapis.com/gmail/v1/users/me/threads/${encodeURIComponent(t.provider_thread_id)}?format=full`,{headers:{Authorization:`Bearer ${access}`}});
     if(!gr.ok){failures++;continue;}
     const gd=await gr.json();
     for(const m of gd.messages||[]){
       const {data:existing}=await db.from("velora_negotiation_messages").select("id").eq("thread_id",t.id).eq("provider_message_id",m.id).maybeSingle();
       if(existing)continue;
       const h=headersOf(m),from=h.from||"",to=h.to||"",sub=h.subject||t.subject||"";
       if(sender&&from.toLowerCase().includes(sender.toLowerCase()))continue;
       const msgBody=bodyOf(m.payload);
       if(!msgBody)continue;
       const receivedAt=m.internalDate?new Date(Number(m.internalDate)).toISOString():new Date().toISOString();
       const {error:insertErr}=await db.from("velora_negotiation_messages").insert({organization_id:org.id,thread_id:t.id,direction:"inbound",provider_message_id:m.id,sender:from,recipient:to,subject:sub,body:msgBody,approval_status:"received",received_at:receivedAt,metadata:{gmail_thread_id:t.provider_thread_id}});
       if(!insertErr){imported++;await db.from("velora_negotiation_threads").update({state:"needs_human",last_external_message_at:receivedAt,updated_at:new Date().toISOString()}).eq("id",t.id);}
     }
   }
   await db.from("velora_action_audit").insert({organization_id:org.id,actor_id:userData.user.id,event_type:"gmail_negotiation_sync",details:{threads_checked:checked,inbound_messages_imported:imported,failures}});
   return json(req,200,{ok:true,threads_checked:checked,inbound_messages_imported:imported,thread_fetch_failures:failures});
 }
 if(!body.action_id||!/^[0-9a-f-]{36}$/i.test(body.action_id))return json(req,400,{error:"Valid action_id required"});
 if(!["email_send","portal_submit"].includes(body.mode||""))return json(req,400,{error:"Unsupported execution mode"});
 const {data:action,error:actionError}=await db.from("velora_action_requests").select("*").eq("id",body.action_id).maybeSingle();
 if(actionError||!action)return json(req,404,{error:"Action not found"});
 const {data:org}=await db.from("organizations").select("id,owner_id").eq("id",action.organization_id).maybeSingle();
 if(!org||org.owner_id!==userData.user.id)return json(req,403,{error:"Workspace owner approval required"});
 if(action.status!=="approved")return json(req,409,{error:"Action must be approved before execution"});
 if(action.approved_by!==org.owner_id||!action.approved_at)return json(req,409,{error:"A recorded workspace-owner approval is required before execution"});
 const {data:approvalValid,error:approvalVerifyError}=await db.rpc("velora_verify_action_approval",{p_action_id:action.id});
 if(approvalVerifyError)return json(req,503,{error:"Could not verify the content-bound owner approval"});
 if(approvalValid!==true)return json(req,409,{error:"The owner approval digest or matching audit event is missing or invalid"});
 if(action.executed_at)return json(req,409,{error:"This action already has an execution record",result:action.result});
 if(body.mode==="email_send"){
   if(action.application_id||action.payload?.auto_send_category==="job_application")return json(req,409,{error:"Application email dispatch is disabled until source status, applicant eligibility and the official employer route are independently verified by trusted server-side evidence"});
   if(!["email","negotiation"].includes(action.action_type))return json(req,400,{error:"This action is not an email or negotiation message"});
   if(!action.recipient||!action.subject||!action.message_body)return json(req,400,{error:"Recipient, subject and message body are required"});
   const {data:policy}=await db.from("velora_communication_policies").select("*").eq("organization_id",action.organization_id).maybeSingle();
   if(!policy?.email_enabled)return json(req,409,{error:"Email workflow is disabled in workspace policy"});
   const businessOutreach=String(action.payload?.auto_send_category||"")==="business_outreach"||!!action.payload?.prospect_id;
   const guardedSend=await claimAndSendEmailAction(db,{organizationId:action.organization_id,recipient:action.recipient,businessOutreach,prospectId:action.payload?.prospect_id||null},action.id,"approved",async()=>{
     let gmail:{accessToken:string,email:string};
     try{gmail=await gmailAccessToken(db,action.organization_id,runtime);}catch(e){return {kind:"oauth_error" as const,message:(e as Error).message};}
     const raw=[`From: ${gmail.email}`,`To: ${action.recipient}`,`Subject: =?UTF-8?B?${btoa(unescape(encodeURIComponent(action.subject)))}?=`,"MIME-Version: 1.0","Content-Type: text/plain; charset=UTF-8","Content-Transfer-Encoding: 8bit","",action.message_body].join("\r\n");
     try {
       const response=await fetcher("https://gmail.googleapis.com/gmail/v1/users/me/messages/send",{method:"POST",headers:{Authorization:`Bearer ${gmail.accessToken}`,"Content-Type":"application/json"},body:JSON.stringify({raw:b64url(raw)})});
       const sent=await response.json();
       if(!response.ok||!sent.id)return {kind:"provider_error" as const};
       return {kind:"sent" as const,sent,sender:gmail.email};
     } catch {
       return {kind:"provider_error" as const};
     }
   });
   if(!guardedSend.ok){
     if(guardedSend.phase==="claim") return json(req,409,{error:"This email action is already being executed or is no longer approved.",reason:guardedSend.reason});
     await db.from("velora_action_requests").update({status:"failed",result:{error:"Outbound safety gate blocked this recipient.",reason:guardedSend.reason},updated_at:new Date().toISOString()}).eq("id",action.id).eq("status","approved");
     await db.from("velora_action_audit").insert({organization_id:action.organization_id,action_request_id:action.id,actor_id:userData.user.id,event_type:"email_send_blocked_safety_gate",details:{reason:guardedSend.reason,recipient_normalized:action.recipient.trim().toLowerCase(),business_outreach:businessOutreach}});
     return json(req,409,{error:"Outbound safety gate blocked this recipient.",reason:guardedSend.reason});
   }
   if(guardedSend.value.kind==="oauth_error"){
     await db.from("velora_action_requests").update({status:"approved",result:{error:guardedSend.value.message},updated_at:new Date().toISOString()}).eq("id",action.id).eq("status","sending");
     return json(req,503,{error:guardedSend.value.message});
   }
   if(guardedSend.value.kind==="provider_error"){
     await db.from("velora_action_requests").update({status:"send_uncertain",result:{error:"Gmail did not confirm message acceptance. Do not retry automatically; check the mailbox."},updated_at:new Date().toISOString()}).eq("id",action.id).eq("status","sending");
     return json(req,502,{error:"Gmail did not confirm message acceptance; check the mailbox before retrying"});
   }
   const {sent,sender}=guardedSend.value;
   const {data:result,error:finalizeError}=await db.rpc("velora_finalize_action_email_send",{
     p_action_id:action.id,
     p_provider_message_id:sent.id,
     p_thread_id:sent.threadId||null,
     p_actor_id:userData.user.id
   });
   if(finalizeError||!result){
     const diagnostic={error:"Gmail accepted the message, but atomic action/audit finalization failed. Do not retry; reconcile the Sent mailbox and action record.",provider_message_id:sent.id,thread_id:sent.threadId||null,finalization_error:String(finalizeError?.message||"finalization RPC returned no result").slice(0,300)};
     const {error:uncertainError}=await db.from("velora_action_requests").update({status:"send_uncertain",result:diagnostic,updated_at:new Date().toISOString()}).eq("id",action.id).eq("status","sending");
     return json(req,502,{error:"Gmail accepted the message, but atomic finalization is unconfirmed. Do not retry.",reconciliation_status:uncertainError?"still_sending_needs_manual_reconciliation":"send_uncertain",result:diagnostic});
   }
   let negotiationHistoryWarning:string|undefined;
   if(action.action_type==="negotiation"&&sent.threadId){
     const {data:thread,error:threadError}=await db.from("velora_negotiation_threads").upsert({organization_id:action.organization_id,action_request_id:action.id,application_id:action.application_id||null,counterparty_email:action.recipient,subject:action.subject,channel:"email",state:"active",provider_thread_id:sent.threadId,created_by:userData.user.id,updated_at:new Date().toISOString()},{onConflict:"organization_id,provider_thread_id"}).select("id").single();
     if(threadError||!thread){
       negotiationHistoryWarning="Gmail accepted the email and the action/audit record is finalized, but the negotiation thread history could not be saved. Do not resend; reconcile the conversation history manually.";
     }else{
       const {error:messageError}=await db.from("velora_negotiation_messages").insert({organization_id:action.organization_id,thread_id:thread.id,direction:"outbound",provider_message_id:sent.id,sender,recipient:action.recipient,subject:action.subject,body:action.message_body,approval_status:"sent",sent_at:new Date().toISOString(),created_by:userData.user.id,metadata:{action_request_id:action.id}});
       if(messageError)negotiationHistoryWarning="Gmail accepted the email and the action/audit record is finalized, but the outbound negotiation message could not be saved. Do not resend; reconcile the conversation history manually.";
     }
   }
   return json(req,200,{ok:true,result,...(negotiationHistoryWarning?{warning:negotiationHistoryWarning}: {})});
 }
 const connectorId=action.payload?.connector_id;
 if(connectorId){const {data:c}=await db.from("velora_portal_connectors").select("*").eq("id",connectorId).eq("organization_id",action.organization_id).maybeSingle();if(c?.integration_enabled&&c.integration_status==="verified"&&(c.supported_actions||[]).includes("submit"))return json(req,501,{error:"No executable adapter is registered in this dispatcher. Execution safely blocked."});}
 const {data:attempt,error:attemptError}=await db.from("velora_portal_submission_attempts").insert({organization_id:action.organization_id,action_request_id:action.id,connector_id:connectorId||null,initiated_by:userData.user.id,attempt_mode:"manual_handoff",status:"awaiting_human",evidence:{target_url:action.target_url||null,note:"No verified portal adapter is configured. Human portal hand-off required."}}).select("id,status").single();
 if(attemptError)return json(req,500,{error:"Could not record portal hand-off"});
 await db.from("velora_action_audit").insert({organization_id:action.organization_id,action_request_id:action.id,actor_id:userData.user.id,event_type:"portal_manual_handoff_prepared",details:{attempt_id:attempt.id,target_url:action.target_url||null}});
 return json(req,200,{ok:true,mode:"manual_handoff",attempt,note:"No portal form was submitted. Continue in the official portal and record its confirmation reference."});
};
}

if(import.meta.main)Deno.serve(createActionDispatcherHandler());