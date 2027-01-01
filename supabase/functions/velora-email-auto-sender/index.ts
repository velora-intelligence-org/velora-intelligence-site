import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { checkOutboundRecipientSafety, sendWithOutboundSafety } from "../_shared/outbound-email-safety.ts";
import { classifySendFailure, classifyProviderOutcome } from "../_shared/outbound-email-reconciliation.ts";
import { withSupabase } from "npm:@supabase/server@1";
import { PDFDocument } from "npm:pdf-lib@1.17.1";
import fontkit from "npm:@pdf-lib/fontkit@1.1.1";
const NOTO_SANS_FONT_URL = "https://raw.githubusercontent.com/google/fonts/main/ofl/notosans/NotoSans%5Bwdth%2Cwght%5D.ttf";
let unicodeFontPromise: Promise<Uint8Array> | null = null;
async function loadUnicodeFont(): Promise<Uint8Array> {
  if (!unicodeFontPromise) unicodeFontPromise = (async () => {
    const response = await fetch(NOTO_SANS_FONT_URL, { signal: AbortSignal.timeout(12000) });
    if (!response.ok) throw new Error("Unicode font download failed; refusing to send PDF.");
    const bytes = new Uint8Array(await response.arrayBuffer());
    if (bytes.length < 100000 || bytes.length > 5000000) throw new Error("Unicode font file failed validation.");
    return bytes;
  })().catch((error) => { unicodeFontPromise = null; throw error; });
  return await unicodeFontPromise;
}
function cleanCvLine(line: string): string {
  return line.replace(/\[([\s\S]*?)\]\([^)]*\)/g, "$1").replace(/\*\*(.*?)\*\*/g, "$1")
    .replace(/__(.*?)__/g, "$1").replace(/\*(.*?)\*/g, "$1").replace(/_(.*?)_/g, "$1")
    .replace(/[\x60]/g, "").replace(/<[^>]*>/g, "").trim();
}
async function createTailoredCvPdf(markdown: string): Promise<Uint8Array> {
  const pdf = await PDFDocument.create();
  pdf.registerFontkit(fontkit);
  const font = await pdf.embedFont(await loadUnicodeFont(), { subset: true });
  const pageSize: [number, number] = [595.28, 841.89], margin = 52, bodySize = 10.2, lineHeight = 14;
  let page = pdf.addPage(pageSize), y = pageSize[1] - margin;
  const ensureSpace = (height: number) => { if (y - height < margin) { page = pdf.addPage(pageSize); y = pageSize[1] - margin; } };
  const drawWrapped = (value: string, size: number, indent = 0) => {
    const words = value.split(/\s+/).filter(Boolean); let line = "";
    const maxWidth = pageSize[0] - margin * 2 - indent;
    for (const word of words) {
      const candidate = line ? line + " " + word : word;
      if (line && font.widthOfTextAtSize(candidate, size) > maxWidth) {
        ensureSpace(lineHeight); page.drawText(line, { x: margin + indent, y, size, font }); y -= lineHeight; line = word;
      } else line = candidate;
    }
    if (line) { ensureSpace(lineHeight); page.drawText(line, { x: margin + indent, y, size, font }); y -= lineHeight; }
  };
  for (const rawLine of markdown.replace(/\r/g, "").split("\n")) {
    const trimmed = rawLine.trim();
    if (!trimmed) { y -= 5; continue; }
    const heading = trimmed.match(/^#{1,3}\s+(.+)$/);
    if (heading) { y -= 4; ensureSpace(22); drawWrapped(cleanCvLine(heading[1]), 12.5); y -= 2; continue; }
    if (/^[-*_]{3,}$/.test(trimmed)) { y -= 5; continue; }
    const bullet = trimmed.match(/^[-*•]\s+(.+)$/);
    if (bullet) { drawWrapped("• " + cleanCvLine(bullet[1]), bodySize, 8); continue; }
    drawWrapped(cleanCvLine(trimmed), bodySize);
  }
  const bytes = new Uint8Array(await pdf.save());
  if (bytes.length < 1000 || String.fromCharCode(...bytes.slice(0, 5)) !== "%PDF-") throw new Error("Generated CV failed PDF validation; email was not sent.");
  return bytes;
}


const cors = {
  "Access-Control-Allow-Origin": "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json"
};
export const EMAIL_AUTO_SENDER_ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
export const EMAIL_AUTO_SENDER_OWNER_ID = "b07f388c-71a4-42d4-9656-71167f21a8fc";
const ORG_ID = EMAIL_AUTO_SENDER_ORG_ID;
const OWNER_ID = EMAIL_AUTO_SENDER_OWNER_ID;
const SENDER = "odorhenry56@gmail.com";
const allowedCategories = new Set(["business_outreach"]);
type EmailSenderRuntime = { env: (key:string)=>string; fetch: typeof fetch };
const defaultEmailSenderRuntime: EmailSenderRuntime = {
  env: (key)=>Deno.env.get(key)||"",
  fetch: (input,init)=>fetch(input,init)
};
const reply = (status:number, body:Record<string,unknown>) =>
  new Response(JSON.stringify(body), {status, headers:cors});
const b64url = (v:string) => btoa(v).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/g,"");
const bytesToB64 = (bytes:Uint8Array) => {
  let binary = "";
  for (let i=0;i<bytes.length;i+=0x8000) binary += String.fromCharCode(...bytes.subarray(i,Math.min(i+0x8000,bytes.length)));
  return btoa(binary);
};
const cleanHeader = (v:string) => v.replace(/[\r\n]+/g," ").trim();
function decode64(v:string) {
  const bin = atob(v);
  return Uint8Array.from(bin, c => c.charCodeAt(0));
}
async function accessToken(db:any, orgId:string, runtime:EmailSenderRuntime) {
  const clientId=runtime.env("GOOGLE_CLIENT_ID"), clientSecret=runtime.env("GOOGLE_CLIENT_SECRET"), keyText=runtime.env("GMAIL_TOKEN_ENCRYPTION_KEY");
  if(!clientId||!clientSecret||!keyText) throw new Error("Google OAuth server configuration is incomplete.");
  const {data:c,error}=await db.from("velora_gmail_connections").select("*").eq("organization_id",orgId).eq("email",SENDER).eq("connection_status","connected").maybeSingle();
  if(error||!c) throw new Error("The authorised Gmail connection is unavailable.");
  const keyBytes=decode64(keyText);
  if(keyBytes.length!==32) throw new Error("Gmail encryption key is invalid.");
  const cryptoKey=await crypto.subtle.importKey("raw",keyBytes,{name:"AES-GCM"},false,["decrypt"]);
  const clear=await crypto.subtle.decrypt({name:"AES-GCM",iv:decode64(c.refresh_token_iv)},cryptoKey,decode64(c.refresh_token_ciphertext));
  const refreshToken=new TextDecoder().decode(clear);
  const response=await runtime.fetch("https://oauth2.googleapis.com/token",{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:new URLSearchParams({client_id:clientId,client_secret:clientSecret,refresh_token:refreshToken,grant_type:"refresh_token"})});
  const data=await response.json();
  if(!response.ok||!data.access_token) throw new Error("Google token refresh failed.");
  if (data.refresh_token) {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const encrypted = await crypto.subtle.encrypt({name:"AES-GCM",iv},cryptoKey,new TextEncoder().encode(String(data.refresh_token)));
    const {error:rotationError}=await db.from("velora_gmail_connections").update({
      refresh_token_ciphertext:bytesToB64(new Uint8Array(encrypted)),
      refresh_token_iv:bytesToB64(iv),
      updated_at:new Date().toISOString()
    }).eq("id",c.id);
    if(rotationError) throw new Error("Google rotated refresh token could not be securely stored; operation stopped.");
  }
  return data.access_token as string;
}
function validEmail(v:string) {
  return /^[A-Z0-9.!#$%&'*+\/=?^`{|}~-]+@[A-Z0-9](?:[A-Z0-9-]{0,61}[A-Z0-9])?(?:\.[A-Z0-9](?:[A-Z0-9-]{0,61}[A-Z0-9])?)+$/i.test(v) && !/[\r\n]/.test(v);
}
async function getAttachment(db:any, applicationId:string, actionSourceUrl:string) {
  const {data:app,error}=await db.from("job_applications")
    .select("id,organization_id,cv_document_id,role_title,application_route,source_url,tailored_cv_draft,cover_letter_draft,application_draft,deadline,submitted_at,status")
    .eq("id",applicationId).eq("organization_id",ORG_ID).maybeSingle();
  if(error||!app||!app.cv_document_id) throw new Error("Job application has no linked source CV document.");
  if(app.submitted_at||String(app.status||"").toLowerCase()==="submitted") throw new Error("This application is already marked submitted; duplicate sending is blocked.");
  if(!/official email/i.test(String(app.application_route||""))) throw new Error("The application record is not confirmed as an official employer email route.");
  if(!["ready for review","ready"].includes(String(app.status||"").toLowerCase())) throw new Error("Application is not in a ready state; preparation or previously submitted records cannot be sent.");
  if(!app.source_url||!/^https:\/\//i.test(String(app.source_url))||String(actionSourceUrl||"")!==String(app.source_url)) throw new Error("The action source URL does not match the application's HTTPS source record.");
  if(app.deadline && new Date(app.deadline+"T23:59:59Z").getTime()<Date.now()) throw new Error("The application deadline has passed; sending is blocked.");
  const tailored=String(app.tailored_cv_draft||"").trim();
  const cover=String(app.cover_letter_draft||"").trim();
  const application=String(app.application_draft||"").trim();
  if(tailored.length<250) throw new Error("A complete role-tailored CV has not been generated. The generic source CV will not be sent.");
  if(cover.length<150||application.length<250) throw new Error("The role-specific cover letter and application answers must be complete before sending.");
  const {data:doc,error:docError}=await db.from("application_documents")
    .select("id,title,file_size_bytes,user_id").eq("id",app.cv_document_id).maybeSingle();
  if(docError||!doc||doc.user_id!==OWNER_ID||Number(doc.file_size_bytes||0)>8000000)
    throw new Error("The linked source CV document is missing or unauthorised.");
  const role=String(app.role_title||"Role").replace(/[^a-z0-9._ -]/gi," ").trim().replace(/\s+/g,"_").slice(0,70)||"Role";
  const bytes=await createTailoredCvPdf(tailored);
  return {name:role+"_Tailored_CV.pdf",mime:"application/pdf",bytes,role:app.role_title};
}
function buildRaw(to:string,subject:string,body:string,attachment?:{name:string,mime:string,bytes:Uint8Array}) {
  const boundary="velora_"+crypto.randomUUID().replace(/-/g,"");
  const encodedSubject="=?UTF-8?B?"+btoa(unescape(encodeURIComponent(subject)))+"?=";
  let mime="From: Velora Partnerships <"+SENDER+">\r\nTo: "+to+"\r\nSubject: "+encodedSubject+"\r\nMIME-Version: 1.0\r\n";
  if(!attachment) mime+="Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n"+btoa(unescape(encodeURIComponent(body)));
  else {
    const content=bytesToB64(attachment.bytes).match(/.{1,76}/g)?.join("\r\n")||"";
    mime+="Content-Type: multipart/mixed; boundary=\""+boundary+"\"\r\n\r\n";
    mime+="--"+boundary+"\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n"+btoa(unescape(encodeURIComponent(body)))+"\r\n";
    mime+="--"+boundary+"\r\nContent-Type: "+attachment.mime+"; name=\""+attachment.name+"\"\r\nContent-Disposition: attachment; filename=\""+attachment.name+"\"\r\nContent-Transfer-Encoding: base64\r\n\r\n"+content+"\r\n--"+boundary+"--";
  }
  return b64url(unescape(encodeURIComponent(mime)));
}
export async function handleEmailAutoSenderRequest(req:any,ctx:any,runtime:EmailSenderRuntime=defaultEmailSenderRuntime) {
  const env=runtime.env;
  const fetcher=runtime.fetch;
  if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
  if(req.method!=="POST") return reply(405,{error:"POST required"});
  // Server-side kill switch: fail closed unless an operator explicitly releases it.
  if(env("VELORA_EMAIL_AUTOMATION_PAUSED") !== "false") return reply(200,{ok:true,paused:true,sent:0,reason:"Email automation is paused until explicitly released by the server-side safety switch."});
  const url=env("SUPABASE_URL"), service=env("SUPABASE_SERVICE_ROLE_KEY");
  if(!url||!service) return reply(503,{error:"Backend configuration unavailable."});
  const db=ctx.supabaseAdmin;
  let request:any={}; try{request=await req.json();}catch{}
  if(request.organization_id&&request.organization_id!==ORG_ID) return reply(403,{error:"Workspace not authorised."});
  const {data:org}=await db.from("organizations").select("id,owner_id").eq("id",ORG_ID).maybeSingle();
  if(!org||org.owner_id!==OWNER_ID) return reply(403,{error:"Workspace owner verification failed."});
  const {data:policy,error:policyError}=await db.from("velora_communication_policies").select("*").eq("organization_id",ORG_ID).maybeSingle();
  if(policyError||!policy?.email_enabled||!policy?.auto_send_enabled||policy?.auto_negotiate_enabled||policy?.approval_required_for_external_messages) {
    return reply(200,{ok:true,skipped:true,reason:"Automatic external email is disabled or requires per-message approval under the workspace communication policy.",sent:0,policy_found:!!policy,policy_error:policyError?.message||null,policy_flags:policy?{email_enabled:policy.email_enabled,auto_send_enabled:policy.auto_send_enabled,auto_negotiate_enabled:policy.auto_negotiate_enabled}:null});
  }
  const cap=Math.min(Math.max(Number(policy.max_auto_emails_per_day)||0,0),50);
  if(cap<1) return reply(200,{ok:true,skipped:true,reason:"Daily automatic email limit is zero.",sent:0});
  const start=new Date(); start.setUTCHours(0,0,0,0);
  const {count:sentToday,error:countError}=await db.from("velora_action_audit").select("id",{count:"exact",head:true}).eq("organization_id",ORG_ID).eq("event_type","email_auto_sent").gte("created_at",start.toISOString());
  if(countError) return reply(503,{error:"Could not verify today's automatic email usage; sending is held."});
  let remaining=Math.max(0,cap-(sentToday||0));
  if(!remaining) return reply(200,{ok:true,sent:0,reason:"Daily sending limit reached.",daily_limit:cap});
  const {data:items,error:loadError}=await db.from("velora_action_requests").select("*").eq("organization_id",ORG_ID).eq("status","queued").eq("action_type","email").order("created_at",{ascending:true}).limit(Math.min(remaining,5));
  if(loadError) return reply(500,{error:"Could not load queued email actions."});
  let sent=0,skipped=0; const results=[];
  for(const action of items||[]) {
    const category=String(action.payload?.auto_send_category||"");
    if(category!=="business_outreach"||!allowedCategories.has(category)||action.requires_human_approval||action.application_id||!action.recipient||!action.subject||!action.message_body||!validEmail(action.recipient)) {
      skipped++; results.push({id:action.id,status:"held",reason:"Missing eligible category, recipient, subject, message or approval clearance."}); continue;
    }
    if(action.risk_level==="high"||action.payload?.contains_price_or_terms||action.payload?.contract_related) {
      skipped++; results.push({id:action.id,status:"held",reason:"High-risk or binding terms require human approval."}); continue;
    }
    if(category==="business_outreach"&&(action.payload?.prospect_verified!==true||action.payload?.contact_basis!=="public_business_contact"||!action.payload?.prospect_id||String(action.payload?.prospect_email||"").toLowerCase()!==String(action.recipient).toLowerCase())) {
      skipped++; results.push({id:action.id,status:"held",reason:"Business outreach requires a verified public business contact recorded on the action, with a matching recipient."}); continue;
    }
    const safety=await checkOutboundRecipientSafety(db,{organizationId:ORG_ID,recipient:action.recipient,businessOutreach:true,prospectId:action.payload?.prospect_id||null});
    if(!safety.ok) {
      const holdResult={error:"Outbound safety gate blocked this recipient.",reason:safety.reason};
      await db.from("velora_action_requests").update({status:"held",result:holdResult,updated_at:new Date().toISOString()}).eq("id",action.id).eq("status","queued");
      await db.from("velora_action_audit").insert({organization_id:ORG_ID,action_request_id:action.id,actor_id:OWNER_ID,event_type:"email_auto_blocked_safety_gate",details:{reason:safety.reason,recipient_normalized:action.recipient.trim().toLowerCase(),business_outreach:true}});
      skipped++; results.push({id:action.id,status:"held",reason:safety.reason}); continue;
    }
    // Only a previously issued server-side enqueue authorization can claim
    // this queue item. The RPC also enforces the live policy and daily cap.
    const {data:claimed,error:claimError}=await db.rpc("velora_claim_auto_email_action",{p_action_id:action.id});
    if(claimError||claimed!==true) {
      skipped++; results.push({id:action.id,status:"held",reason:claimError?"trusted_auto_authorization_check_failed":"missing_or_expired_auto_authorization_or_daily_cap"}); continue;
    }
    let sendStarted=false;
    try {
      const guardedSend=await sendWithOutboundSafety(db,{organizationId:ORG_ID,recipient:action.recipient,businessOutreach:category==="business_outreach",prospectId:action.payload?.prospect_id||null},async()=>{
        const access=await accessToken(db,ORG_ID,runtime);
        const raw=buildRaw(action.recipient,cleanHeader(action.subject),String(action.message_body));
        sendStarted=true;
        const response=await fetcher("https://gmail.googleapis.com/gmail/v1/users/me/messages/send",{method:"POST",headers:{Authorization:"Bearer "+access,"Content-Type":"application/json"},body:JSON.stringify({raw})});
        return {response,data:await response.json()};
      });
      if(!guardedSend.ok) {
        const holdResult={error:"Outbound safety gate blocked this recipient.",reason:guardedSend.reason};
        await db.from("velora_action_requests").update({status:"held",result:holdResult,updated_at:new Date().toISOString()}).eq("id",action.id).eq("status","sending");
        await db.from("velora_action_audit").insert({organization_id:ORG_ID,action_request_id:action.id,actor_id:OWNER_ID,event_type:"email_auto_blocked_safety_gate",details:{reason:guardedSend.reason,recipient_normalized:action.recipient.trim().toLowerCase(),business_outreach:category==="business_outreach"}});
        skipped++; results.push({id:action.id,status:"held",reason:guardedSend.reason}); continue;
      }
      const {response,data}=guardedSend.value;
      if(classifyProviderOutcome(response.ok, data?.id) !== "accepted") {
        const providerError = String(data?.error?.message || data?.error_description || data?.message || "Gmail did not return a message ID").slice(0,400);
        const providerCode = String(data?.error?.status || data?.error?.code || "").slice(0,80);
        const diagnostic = {error:"Gmail did not confirm message acceptance. Do not retry automatically.",provider_response_status:response.status,provider_error_code:providerCode,provider_error_message:providerError};
        await db.from("velora_action_requests").update({status:"send_uncertain",result:diagnostic,updated_at:new Date().toISOString()}).eq("id",action.id).eq("status","sending");
        results.push({id:action.id,status:"send_uncertain",provider_response_status:response.status,provider_error_code:providerCode,provider_error_message:providerError}); continue;
      }
      const {data:result,error:finalizeError}=await db.rpc("velora_finalize_auto_email_send",{
        p_action_id:action.id,
        p_provider_message_id:data.id,
        p_thread_id:data.threadId||null,
        p_actor_id:OWNER_ID
      });
      if(finalizeError||!result) {
        const diagnostic={error:"Gmail accepted the message, but transactional action/audit finalization failed. Do not retry; reconcile the Sent mailbox and action record.",provider_message_id:data.id,finalization_error:String(finalizeError?.message||"finalization RPC returned no result").slice(0,300)};
        await db.from("velora_action_requests").update({status:"send_uncertain",result:diagnostic,updated_at:new Date().toISOString()}).eq("id",action.id).eq("status","sending");
        results.push({id:action.id,status:"send_uncertain",reason:"provider_accepted_finalization_unconfirmed",provider_message_id:data.id});
        continue;
      }
      sent++; results.push({id:action.id,status:"provider_accepted"});
    } catch(e) {
      await db.from("velora_action_requests").update({status:classifySendFailure(sendStarted),result:{error:String((e as Error).message||e).slice(0,500)},updated_at:new Date().toISOString()}).eq("id",action.id).eq("status","sending");
      results.push({id:action.id,status:"held",reason:String((e as Error).message||e).slice(0,250)});
    }
  }
  return reply(200,{ok:true,sent,held:skipped,results,daily_limit:cap,sent_today_before:sentToday||0});
}

export default { fetch: withSupabase({auth:"secret:velora_scheduler"}, (req,ctx)=>
  handleEmailAutoSenderRequest(req,ctx)
)};
