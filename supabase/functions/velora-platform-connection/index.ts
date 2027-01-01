import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const env = (k: string) => Deno.env.get(k) || "";
const secretKey = () => env("SUPABASE_SERVICE_ROLE_KEY") || env("SUPABASE_SECRET_KEY") || (() => { try { return JSON.parse(env("SUPABASE_SECRET_KEYS") || "{}").default || ""; } catch { return ""; } })();
const publishableKey = () => env("SUPABASE_ANON_KEY") || env("SUPABASE_PUBLISHABLE_KEY") || (() => { try { return JSON.parse(env("SUPABASE_PUBLISHABLE_KEYS") || "{}").default || ""; } catch { return ""; } })();
const allowedOrigins = new Set(["https://odorhenry002.github.io","https://velora-intelligence-org.github.io","https://velora-intelligence-site.netlify.app","https://velora-intelligence-site.vercel.app","https://velora-intelligence-site-org.vercel.app"]);
const appUrl = env("VELORA_ACCOUNT_CENTRE_URL") || "https://velora-intelligence-org.github.io/velora-intelligence-site/platform-connections.html";
const cors = (req: Request) => {
  const origin = req.headers.get("Origin") || "";
  return { "Access-Control-Allow-Origin": allowedOrigins.has(origin) ? origin : "https://velora-intelligence-org.github.io",
    "Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods":"GET, POST, OPTIONS", "Vary":"Origin" };
};
const json = (req: Request, body: unknown, status=200) => new Response(JSON.stringify(body), {status,headers:{...cors(req),"Content-Type":"application/json","Cache-Control":"no-store"}});
const b64url = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/g,"");
const sha = async (s: string) => [...new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(s)))].map(x=>x.toString(16).padStart(2,"0")).join("");
const random = (n=32) => { const b=crypto.getRandomValues(new Uint8Array(n)); return b64url(b); };
const safeJson = async (r: Response) => { try { return await r.json(); } catch { return {}; } };
type Provider = { enabled:boolean; client_id_env:string; client_secret_env:string; authorization_url:string; token_url:string; redirect_uri?:string; scopes:string[]; required_scopes?:string[]; identity_url:string; revoke_url?:string; test_url?:string; client_auth_method?:"client_secret_post"|"client_secret_basic"; identity_email_path?:string; identity_id_path?:string; };
function providers(): Record<string,Provider> { try { return JSON.parse(env("VELORA_OAUTH_PROVIDERS") || "{}"); } catch { return {}; } }
function getPath(o:any,path?:string): any { if(!path) return undefined; return path.split(".").reduce((v,k)=>v==null?undefined:v[k],o); }
function tokenRequest(url:string, params:URLSearchParams, cfg:Provider) {
  const headers = new Headers({"Content-Type":"application/x-www-form-urlencoded","Accept":"application/json"});
  if ((cfg.client_auth_method || "client_secret_post")==="client_secret_basic") {
    const id=env(cfg.client_id_env), secret=env(cfg.client_secret_env);
    headers.set("Authorization","Basic "+btoa(id+":"+secret));
    params.delete("client_id"); params.delete("client_secret");
  }
  return fetch(url,{method:"POST",headers,body:params,signal:AbortSignal.timeout(20000),redirect:"error"});
}
async function getIdentity(token:string,cfg:Provider) {
  const r=await fetch(cfg.identity_url,{headers:{Authorization:"Bearer "+token,Accept:"application/json"},signal:AbortSignal.timeout(15000),redirect:"error"});
  const data=await safeJson(r);
  if(!r.ok) throw new Error("Identity verification failed (HTTP "+r.status+").");
  return data;
}
function dbClient() { const u=env("SUPABASE_URL"), k=secretKey(); if(!u||!k) throw new Error("Backend configuration missing."); return createClient(u,k,{auth:{persistSession:false,autoRefreshToken:false}}); }
async function authenticated(req:Request,db:any) {
  const a=req.headers.get("Authorization")||"";
  if(!a.startsWith("Bearer ")) throw new Error("Sign in to Velora first.");
  const userClient=createClient(env("SUPABASE_URL"),publishableKey(),{global:{headers:{Authorization:a}},auth:{persistSession:false,autoRefreshToken:false}});
  const {data,error}=await userClient.auth.getUser(a.slice(7));
  if(error||!data.user) throw new Error("Your Velora session is invalid or expired.");
  return data.user;
}
async function assertWorkspace(db:any,org:string,userId:string) {
  const {data:o}=await db.from("organizations").select("id,owner_id").eq("id",org).maybeSingle();
  if(!o) throw new Error("Workspace not found.");
  if(o.owner_id===userId) return;
  const {data:m}=await db.from("organization_members").select("role").eq("organization_id",org).eq("user_id",userId).maybeSingle();
  if(!["owner","admin"].includes(String(m?.role||"").toLowerCase())) throw new Error("Workspace owner or administrator permission is required.");
}
async function event(db:any,org:string,provider:string,actor:string|null,type:string,outcome:string,scopes:string[]=[],error?:string,details:Record<string,unknown>={}) {
  await db.from("velora_platform_connection_events").insert({organization_id:org,provider_key:provider,actor_user_id:actor,event_type:type,outcome,granted_scopes:scopes,error_code:error||null,details});
}
function cfgFor(key:string):Provider {
  const c=providers()[key];
  if(!c || c.enabled!==true) throw new Error("This platform does not have an approved OAuth/API connector configured. Use its official portal until an authorised integration is available.");
  const required=["client_id_env","client_secret_env","authorization_url","token_url","identity_url"];
  if(required.some(k=>!String((c as any)[k]||"").trim()) || !Array.isArray(c.scopes)) throw new Error("Provider OAuth configuration is incomplete.");
  if(!env(c.client_id_env) || !env(c.client_secret_env)) throw new Error("Provider client credentials are not configured in server-side secrets.");
  for(const u of [c.authorization_url,c.token_url,c.identity_url,c.revoke_url,c.test_url].filter(Boolean) as string[]) {
    const parsed=new URL(u); if(parsed.protocol!=="https:") throw new Error("Provider endpoints must use HTTPS.");
  }
  return c;
}
Deno.serve(async(req:Request)=>{
  if(req.method==="OPTIONS") return new Response("ok",{headers:cors(req)});
  try {
    const db=dbClient();
    if(req.method==="GET") {
      const u=new URL(req.url), code=u.searchParams.get("code"), state=u.searchParams.get("state"), error=u.searchParams.get("error");
      if(error||!code||!state) return Response.redirect(appUrl+"?connection=authorization_failed",303);
      const hash=await sha(state);
      const {data:pending}=await db.from("velora_platform_oauth_states").select("*").eq("state_hash",hash).is("consumed_at",null).gt("expires_at",new Date().toISOString()).maybeSingle();
      if(!pending) return new Response("Authorisation request expired or already used. Return to Velora and start again.",{status:400});
      const {data:claimed}=await db.from("velora_platform_oauth_states").update({consumed_at:new Date().toISOString()}).eq("id",pending.id).is("consumed_at",null).select("id").maybeSingle();
      if(!claimed) return new Response("Authorisation request has already been used.",{status:400});
      let cfg:Provider;
      try { cfg=cfgFor(pending.provider_key); } catch { return Response.redirect(appUrl+"?connection=provider_not_configured",303); }
      const redirectUri=cfg.redirect_uri||env("SUPABASE_URL")+"/functions/v1/velora-platform-connection";
      const params=new URLSearchParams({grant_type:"authorization_code",code,redirect_uri:redirectUri,code_verifier:pending.code_verifier});
      if((cfg.client_auth_method||"client_secret_post")==="client_secret_post") { params.set("client_id",env(cfg.client_id_env)); params.set("client_secret",env(cfg.client_secret_env)); }
      const tr=await tokenRequest(cfg.token_url,params,cfg), td:any=await safeJson(tr);
      if(!tr.ok||!td.access_token) { await event(db,pending.organization_id,pending.provider_key,pending.user_id,"authorization_failed","failure",[], "token_exchange_failed"); return Response.redirect(appUrl+"?connection=token_exchange_failed",303); }
      const identity=await getIdentity(String(td.access_token),cfg);
      const email=getPath(identity,cfg.identity_email_path)||identity.email||identity.emailAddress||null;
      const externalId=getPath(identity,cfg.identity_id_path)||identity.id||identity.sub||null;
      const granted=String(td.scope||pending.requested_scopes.join(" ")).split(/[ ,]+/).filter(Boolean);
      const required=cfg.required_scopes||[];
      if(required.some(s=>!granted.includes(s))) { await event(db,pending.organization_id,pending.provider_key,pending.user_id,"authorization_failed","failure",granted,"required_scope_missing"); return Response.redirect(appUrl+"?connection=missing_permissions",303); }
      const expiresAt=td.expires_in?new Date(Date.now()+Number(td.expires_in)*1000).toISOString():null;
      const tokenPayload={access_token:String(td.access_token),refresh_token:td.refresh_token?String(td.refresh_token):null,token_type:String(td.token_type||"Bearer"),scope:granted,expires_at:expiresAt};
      const {error:saveError}=await db.rpc("velora_store_platform_oauth_tokens",{p_organization_id:pending.organization_id,p_provider_key:pending.provider_key,p_user_id:pending.user_id,p_token_payload:tokenPayload,p_external_account_ref:externalId?String(externalId):null,p_connected_identity:email?String(email):null,p_granted_scopes:granted,p_token_expires_at:expiresAt,p_token_type:String(td.token_type||"Bearer")});
      if(saveError) { await event(db,pending.organization_id,pending.provider_key,pending.user_id,"authorization_failed","failure",granted,"secure_token_storage_failed"); return new Response("Velora could not securely store the connection. No connection was activated.",{status:500}); }
      await event(db,pending.organization_id,pending.provider_key,pending.user_id,"authorization_succeeded","success",granted,undefined,{identity:email||externalId||"verified"});
      return Response.redirect(appUrl+"?connection=connected&provider="+encodeURIComponent(pending.provider_key),303);
    }
    if(req.method!=="POST") return json(req,{error:"POST required."},405);
    const user=await authenticated(req,db);
    const body=await req.json(), action=String(body.action||""), provider=String(body.provider_key||"").toLowerCase(), org=String(body.organization_id||"");
    if(!/^[0-9a-f-]{36}$/i.test(org)||!/^[a-z0-9_-]{2,80}$/.test(provider)) return json(req,{error:"Valid workspace and provider identifiers are required."},400);
    await assertWorkspace(db,org,user.id);
    const {data:registry}=await db.from("velora_platform_account_registry").select("id,provider_key,account_status,connection_status").eq("organization_id",org).eq("provider_key",provider).maybeSingle();
    if(!registry) return json(req,{error:"Register this platform in the Account Centre before connecting it."},404);
    if(action==="start") {
      const cfg=cfgFor(provider), state=random(32), verifier=random(48), challenge=b64url(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(verifier))));
      const redirectUri=cfg.redirect_uri||env("SUPABASE_URL")+"/functions/v1/velora-platform-connection";
      const expires=new Date(Date.now()+10*60*1000).toISOString();
      const {error:insertError}=await db.from("velora_platform_oauth_states").insert({state_hash:await sha(state),provider_key:provider,organization_id:org,user_id:user.id,code_verifier:verifier,requested_scopes:cfg.scopes,redirect_after:appUrl,expires_at:expires});
      if(insertError) return json(req,{error:"Could not create a secure one-time authorisation request."},500);
      const authUrl=new URL(cfg.authorization_url);
      authUrl.searchParams.set("client_id",env(cfg.client_id_env)); authUrl.searchParams.set("redirect_uri",redirectUri);
      authUrl.searchParams.set("response_type","code"); authUrl.searchParams.set("scope",cfg.scopes.join(" "));
      authUrl.searchParams.set("state",state); authUrl.searchParams.set("code_challenge",challenge); authUrl.searchParams.set("code_challenge_method","S256");
      if(provider!=="") { authUrl.searchParams.set("access_type","offline"); authUrl.searchParams.set("prompt","consent"); }
      await db.from("velora_platform_account_registry").update({connection_status:"connection_pending",connection_method:"oauth",updated_at:new Date().toISOString()}).eq("id",registry.id);
      await event(db,org,provider,user.id,"authorization_started","pending",cfg.scopes);
      return json(req,{authorization_url:authUrl.toString(),provider_key:provider,requested_scopes:cfg.scopes,expires_at:expires,notice:"Review the provider's permission screen before approving."});
    }
    if(action==="test") {
      const cfg=cfgFor(provider);
      const {data:tokenData,error:readError}=await db.rpc("velora_read_platform_oauth_tokens",{p_organization_id:org,p_provider_key:provider});
      if(readError||!tokenData?.access_token) return json(req,{error:"No active token is available. Reconnect this platform."},409);
      let tokens=tokenData;
      if(tokens.expires_at && new Date(tokens.expires_at).getTime()<Date.now()+60000) {
        if(!tokens.refresh_token) { await db.rpc("velora_mark_platform_connection",{p_organization_id:org,p_provider_key:provider,p_status:"reconnect_required",p_error:"Access token expired and provider supplied no refresh token."}); return json(req,{error:"Reconnect required: no refresh token is available."},409); }
        const rp=new URLSearchParams({grant_type:"refresh_token",refresh_token:tokens.refresh_token});
        if((cfg.client_auth_method||"client_secret_post")==="client_secret_post") {rp.set("client_id",env(cfg.client_id_env));rp.set("client_secret",env(cfg.client_secret_env));}
        const rr=await tokenRequest(cfg.token_url,rp,cfg), rd:any=await safeJson(rr);
        if(!rr.ok||!rd.access_token) {await db.rpc("velora_mark_platform_connection",{p_organization_id:org,p_provider_key:provider,p_status:"reconnect_required",p_error:"Provider token refresh failed."});await event(db,org,provider,user.id,"connection_error","failure",tokens.scope||[],"refresh_failed");return json(req,{error:"Provider token refresh failed; reconnect required."},502);}
        tokens={...tokens,access_token:rd.access_token,refresh_token:rd.refresh_token||tokens.refresh_token,expires_at:rd.expires_in?new Date(Date.now()+Number(rd.expires_in)*1000).toISOString():null,scope:String(rd.scope||tokens.scope?.join(" ")).split(/[ ,]+/).filter(Boolean)};
        const {error:saveErr}=await db.rpc("velora_store_platform_oauth_tokens",{p_organization_id:org,p_provider_key:provider,p_user_id:user.id,p_token_payload:tokens,p_external_account_ref:null,p_connected_identity:null,p_granted_scopes:tokens.scope||[],p_token_expires_at:tokens.expires_at,p_token_type:tokens.token_type||"Bearer"});
        if(saveErr) return json(req,{error:"Refreshed token could not be stored securely."},500);
        await event(db,org,provider,user.id,"token_refreshed","success",tokens.scope||[]);
      }
      const endpoint=cfg.test_url||cfg.identity_url;
      const testResponse=await fetch(endpoint,{headers:{Authorization:"Bearer "+tokens.access_token,Accept:"application/json"},signal:AbortSignal.timeout(15000),redirect:"error"});
      if(!testResponse.ok) {await db.rpc("velora_mark_platform_connection",{p_organization_id:org,p_provider_key:provider,p_status:testResponse.status===401?"reconnect_required":"error",p_error:"Connection test returned HTTP "+testResponse.status});await event(db,org,provider,user.id,"connection_tested","failure",tokens.scope||[],"test_http_"+testResponse.status);return json(req,{connected:false,http_status:testResponse.status,error:"Provider connection test failed."},502);}
      const identity=await safeJson(testResponse);
      await db.rpc("velora_mark_platform_connection",{p_organization_id:org,p_provider_key:provider,p_status:"connected",p_error:null});
      await event(db,org,provider,user.id,"connection_tested","success",tokens.scope||[],undefined,{identity_verified:!!(getPath(identity,cfg.identity_id_path)||identity.id||identity.sub||getPath(identity,cfg.identity_email_path)||identity.email)});
      return json(req,{connected:true,provider_key:provider,identity:getPath(identity,cfg.identity_email_path)||identity.email||"Authorised provider account",tested_at:new Date().toISOString(),scopes:tokens.scope||[]});
    }
    if(action==="revoke") {
      let cfg:Provider|null=null; try{cfg=cfgFor(provider);}catch{}
      const {data:tokens}=await db.rpc("velora_read_platform_oauth_tokens",{p_organization_id:org,p_provider_key:provider});
      let remoteRevoked=false;
      if(cfg?.revoke_url&&tokens?.access_token) {
        const p=new URLSearchParams({token:tokens.refresh_token||tokens.access_token});
        const rv=await fetch(cfg.revoke_url,{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:p,signal:AbortSignal.timeout(12000),redirect:"error"});
        remoteRevoked=rv.ok;
      }
      await db.rpc("velora_revoke_platform_oauth_tokens",{p_organization_id:org,p_provider_key:provider});
      await event(db,org,provider,user.id,"connection_revoked","success",[],undefined,{remote_revocation_confirmed:remoteRevoked});
      return json(req,{revoked:true,remote_revocation_confirmed:remoteRevoked,notice:remoteRevoked?"Provider confirmed token revocation.":"Velora securely disabled and erased its local token copy. If the provider has no configured revocation endpoint, revoke Velora access in that provider's security settings too."});
    }
    return json(req,{error:"Supported actions are start, test and revoke."},400);
  } catch(e) {
    const message=String((e as Error)?.message||e);
    const status=message.includes("Sign in")?401:message.includes("permission")||message.includes("Workspace owner")?403:400;
    return json(req,{error:message.slice(0,400)},status);
  }
});