import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const allowedOrigins = new Set(["https://odorhenry002.github.io","https://velora-intelligence-site.netlify.app","https://velora-intelligence-site.vercel.app"]);
const headers = (origin:string) => ({
  "Access-Control-Allow-Origin": allowedOrigins.has(origin) ? origin : "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods":"POST, OPTIONS",
  "Content-Type":"application/json",
  "Vary":"Origin"
});
const reply=(body:unknown,status=200,origin="")=>new Response(JSON.stringify(body),{status,headers:headers(origin)});
Deno.serve(async(req:Request)=>{
 const origin=req.headers.get("origin")||"";
 if(req.method==="OPTIONS") return new Response("ok",{headers:headers(origin)});
 if(req.method!=="POST") return reply({error:"Method not allowed"},405,origin);
 if(origin&&!allowedOrigins.has(origin)) return reply({error:"Origin not allowed"},403,origin);
 const url=Deno.env.get("SUPABASE_URL");
 const key=Deno.env.get("SUPABASE_ANON_KEY")||Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
 const auth=req.headers.get("Authorization")||"";
 if(!url||!key) return reply({error:"Service configuration unavailable"},503,origin);
 if(!auth.startsWith("Bearer ")) return reply({error:"Sign in required"},401,origin);
 const db=createClient(url,key,{global:{headers:{Authorization:auth}},auth:{persistSession:false,autoRefreshToken:false}});
 const {data:userData,error:userError}=await db.auth.getUser();
 if(userError||!userData.user) return reply({error:"Session invalid; sign in again"},401,origin);
 let body:{handoff_id?:string;questions?:unknown};
 try{body=await req.json()}catch{return reply({error:"Invalid JSON"},400,origin)}
 const id=String(body.handoff_id||"");
 if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id)) return reply({error:"Valid handoff ID required"},400,origin);
 if(!Array.isArray(body.questions)||body.questions.length<1||body.questions.length>15) return reply({error:"Capture between 1 and 15 questions per save"},400,origin);
 const {data:handoff,error:handoffError}=await db.from("velora_application_portal_handoffs").select("id,organization_id,initiated_by,state,expires_at").eq("id",id).maybeSingle();
 if(handoffError||!handoff) return reply({error:"Handoff not found or access denied"},404,origin);
 if(handoff.initiated_by!==userData.user.id) return reply({error:"Only the handoff owner may add portal questions"},403,origin);
 if(!["prepared","awaiting_user","opened"].includes(handoff.state)) return reply({error:"This handoff is no longer active"},409,origin);
 if(handoff.expires_at&&new Date(handoff.expires_at).getTime()<Date.now()) return reply({error:"Handoff expired; create a new one"},410,origin);
 const allowedTypes=new Set(["text","textarea","email","tel","number","date","select","radio","checkbox","file","url","unknown"]);
 const rows=[];
 for(const item of body.questions){
  if(!item||typeof item!=="object") return reply({error:"Invalid question item"},400,origin);
  const q=item as Record<string,unknown>;
  const prompt=String(q.prompt||"").trim();
  const fieldType=String(q.field_type||"unknown");
  const opts=Array.isArray(q.options)?q.options.slice(0,30).map(x=>String(x).slice(0,200)): [];
  if(!prompt||prompt.length>2000||!allowedTypes.has(fieldType)) return reply({error:"Each question needs a prompt (max 2,000 chars) and supported field type"},400,origin);
  rows.push({handoff_id:id,organization_id:handoff.organization_id,field_key:q.field_key?String(q.field_key).slice(0,200):null,prompt,field_type:fieldType,is_required:q.is_required===true,options:opts,draft_answer:null,evidence_refs:[],confidence:null,answer_status:"needs_user_input",portal_field_snapshot:{captured_by:"user",capture_method:"manual_paste",captured_at:new Date().toISOString()}});
 }
 const {data:saved,error:saveError}=await db.from("velora_application_portal_questions").insert(rows).select("id,prompt,field_type,is_required,answer_status");
 if(saveError) return reply({error:"Could not save questions: "+saveError.message},400,origin);
 const {error:updateError}=await db.from("velora_application_portal_handoffs").update({state:"opened",opened_at:new Date().toISOString(),question_snapshot:saved.map(q=>({id:q.id,prompt:q.prompt,field_type:q.field_type,is_required:q.is_required}))}).eq("id",id);
 if(updateError) return reply({error:"Questions saved but handoff snapshot update failed: "+updateError.message,saved_count:saved.length},500,origin);
 return reply({saved_count:saved.length,questions:saved,message:"Questions captured. Answers remain unconfirmed until reviewed."},200,origin);
});