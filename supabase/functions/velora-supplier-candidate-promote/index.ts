import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";
const URL = "https://gecptrxvdjwdtlktmmry.supabase.co";
const PUBLIC_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? (() => { try { const x=JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); return x.default ?? ""; } catch { return ""; } })();
const clean=(v:unknown,n=2000)=>typeof v==="string"?v.trim().slice(0,n):"";
const safe=(v:unknown)=>{const s=clean(v,2048);try{const u=new URL(s);return u.protocol==="https:"&&!u.username&&!u.password?u.toString():null}catch{return null}};
Deno.serve(async(req)=>{
  const origin = req.headers.get("origin") || "";
  const cors = veloraCorsHeaders(origin, "POST, OPTIONS");
  const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return reply({ error: "Origin not allowed" }, 403);
 if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
 if(req.method!=="POST") return reply({error:"POST required."},405);
 if(req.headers.get("origin")!==ORIGIN) return reply({error:"Origin not allowed."},403);
 if(!PUBLIC_KEY||!SERVICE_KEY) return reply({error:"Server-side credentials are not configured."},503);
 const auth=req.headers.get("Authorization")??"";
 if(!auth.startsWith("Bearer ")) return reply({error:"Sign in to Velora first."},401);
 const userDb=createClient(URL,PUBLIC_KEY,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:auth}}});
 const {data:ud,error:ue}=await userDb.auth.getUser(auth.slice(7));
 if(ue||!ud.user) return reply({error:"Session invalid or expired."},401);
 let body:any={}; try{body=await req.json()}catch{return reply({error:"Invalid JSON."},400)}
 const id=clean(body.candidate_id,80);
 if(!/^[0-9a-f-]{36}$/i.test(id)) return reply({error:"A valid candidate ID is required."},400);
 const admin=createClient(URL,SERVICE_KEY,{auth:{persistSession:false,autoRefreshToken:false}});
 try{
  const {data:members,error:me}=await userDb.from("organization_members").select("organization_id,role,organizations(name)").eq("user_id",ud.user.id);
  if(me) throw me;
  if(!members?.length) return reply({error:"Workspace membership required."},403);
  const m=members.find((x:any)=>String(x.organizations?.name??"").trim()==="VELORA INTELLIGENCE")??members[0];
  const orgId=m.organization_id;
  const {data:org,error:oe}=await admin.from("organizations").select("id,owner_id").eq("id",orgId).maybeSingle();
  if(oe) throw oe;
  const role=String(m.role??"").toLowerCase();
  if(!org||(org.owner_id!==ud.user.id&&!["owner","admin"].includes(role))) return reply({error:"Only a workspace owner or administrator may promote supplier candidates."},403);
  const {data:c,error:ce}=await admin.from("supplier_discovery_candidates").select("id,organization_id,request_id,supplier_name,country,website_url,source_name,source_url,evidence_excerpt,match_score,match_explanation,review_status").eq("id",id).eq("organization_id",orgId).maybeSingle();
  if(ce) throw ce;
  if(!c) return reply({error:"Candidate not found in this workspace."},404);
  if(c.review_status!=="shortlisted"&&c.review_status!=="promoted_to_lead") return reply({error:"Shortlist the candidate before promoting it."},409);
  const source=safe(c.source_url),website=c.website_url?safe(c.website_url):null;
  if(!source|| (c.website_url&&!website)) return reply({error:"Candidate source or website URL is not valid HTTPS."},422);
  const {data:existing,error:ex}=await admin.from("supplier_sourcing_leads").select("id").eq("organization_id",orgId).eq("source_url",source).eq("supplier_name",c.supplier_name).maybeSingle();
  if(ex) throw ex;
  if(existing){
   if(c.review_status!=="promoted_to_lead"){
    const {error:up}=await admin.from("supplier_discovery_candidates").update({review_status:"promoted_to_lead"}).eq("id",id).eq("organization_id",orgId).eq("review_status","shortlisted");
    if(up) throw up;
   }
   return reply({ok:true,already_exists:true,lead_id:existing.id,review_status:"promoted_to_lead",verification_status:"unverified",outreach_status:"not_contacted"});
  }
  const {data:lead,error:le}=await admin.from("supplier_sourcing_leads").insert({
   organization_id:orgId,request_id:c.request_id,supplier_id:null,supplier_name:c.supplier_name,country:c.country,
   website_url:website,source_url:source,evidence_summary:c.evidence_excerpt,
   match_reason:JSON.stringify({match_score:c.match_score,match_explanation:c.match_explanation,reviewed_by:ud.user.id,reviewed_at:new Date().toISOString(),note:"Promoted from shortlisted evidence; identity, capability and eligibility remain unverified."}),
   verification_status:"unverified",outreach_status:"not_contacted",created_by:ud.user.id
  }).select("id").single();
  if(le) throw le;
  const {data:updated,error:up}=await admin.from("supplier_discovery_candidates").update({review_status:"promoted_to_lead"}).eq("id",id).eq("organization_id",orgId).eq("review_status","shortlisted").select("id").maybeSingle();
  if(up||!updated){
   await admin.from("supplier_sourcing_leads").delete().eq("id",lead.id).eq("organization_id",orgId);
   return reply({error:up?.message??"Candidate review state changed; promotion was rolled back. Refresh and try again."},409);
  }
  return reply({ok:true,lead_id:lead.id,review_status:"promoted_to_lead",verification_status:"unverified",outreach_status:"not_contacted",note:"Lead created with evidence. No supplier verification or external contact was performed."});
 }catch(e){return reply({error:e instanceof Error?e.message:"Supplier promotion failed."},500)}
});