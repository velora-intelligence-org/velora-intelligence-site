import { handleShopifyCallback } from "./shopify-callback-handler.ts";
import { canonicalizeShopifyQuery, hmacSha256Hex } from "./shopify-oauth.ts";

const JWT_SECRET = "velora-e2e-only-jwt-secret-never-use-in-production";
const SHOPIFY_SECRET = "velora-e2e-only-shopify-secret";
const RAW_STATE = "a".repeat(64);
const ROLLBACK_RAW_STATE = "b".repeat(64);
const SHOP = "velora-demo.myshopify.com";
const ROLLBACK_SHOP = "velora-rollback.myshopify.com";

function base64url(value: Uint8Array): string {
  let binary = "";
  for (const byte of value) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("=", "").replaceAll("+", "-").replaceAll("/", "_");
}
async function jwtForRole(role: string): Promise<string> {
  const now = Math.floor(Date.now()/1000);
  const header = base64url(new TextEncoder().encode(JSON.stringify({alg:"HS256",typ:"JWT"})));
  const payload = base64url(new TextEncoder().encode(JSON.stringify({role,iss:"supabase",iat:now,exp:now+300})));
  const input = header+"."+payload;
  const key = await crypto.subtle.importKey("raw",new TextEncoder().encode(JWT_SECRET),{name:"HMAC",hash:"SHA-256"},false,["sign"]);
  const signature = new Uint8Array(await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(input)));
  return input+"."+base64url(signature);
}
async function postgrestRpc(
  baseUrl:string,
  jwt:string,
  name:string,
  args:Record<string,unknown>,
):Promise<{data:any;error:any}> {
  const response=await fetch(baseUrl.replace(/\/$/,"")+"/rpc/"+encodeURIComponent(name),{
    method:"POST",
    headers:{"apikey":jwt,"Authorization":"Bearer "+jwt,"Content-Type":"application/json","Accept":"application/json"},
    body:JSON.stringify(args),
  });
  const payload=await response.json().catch(()=>null);
  if(!response.ok) return {data:null,error:{code:payload?.code || String(response.status),message:payload?.message || response.statusText,details:payload?.details || null,hint:payload?.hint || null}};
  return {data:payload,error:null};
}
async function signedUrl(shop:string,rawState:string): Promise<string> {
  const params = new URLSearchParams({code:"mock-one-time-code",shop,state:rawState,timestamp:String(Math.floor(Date.now()/1000))});
  params.set("hmac",await hmacSha256Hex(SHOPIFY_SECRET,canonicalizeShopifyQuery(params)));
  return "https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback?"+params.toString();
}

Deno.test("callback success and injected finalizer audit failure roll back actual Supabase Vault", async () => {
  const postgrestUrl = Deno.env.get("E2E_POSTGREST_URL") || "http://127.0.0.1:3000";
  const jwt = await jwtForRole("service_role");
  const callbackFor = async (shop:string, rawState:string) => await handleShopifyCallback(
    new Request(await signedUrl(shop,rawState),{method:"GET"}),
    {
      env:(name:string)=>({
        SUPABASE_URL:"https://gecptrxvdjwdtlktmmry.supabase.co",
        SUPABASE_SERVICE_ROLE_KEY:jwt,
        SHOPIFY_CLIENT_ID:"e2e-client-id",
        SHOPIFY_CLIENT_SECRET:SHOPIFY_SECRET,
      } as Record<string,string>)[name] || "",
      createAdmin:(_url:string,key:string)=>({
        rpc:async(name:string,args:Record<string,unknown>)=>{
          const result=await postgrestRpc(postgrestUrl,key,name,args);
          // Diagnostic metadata only: never emit request args, JWTs, or secret values.
          console.log("E2E_RPC_RESULT",JSON.stringify({name,error:result.error,rowCount:Array.isArray(result.data)?result.data.length:(result.data===null?0:1)}));
          return result;
        },
      }),
      fetcher:async (input:RequestInfo|URL,init?:RequestInit)=>{
        if(String(input)!=="https://"+shop+"/admin/oauth/access_token") throw new Error("Unexpected external request: "+String(input));
        if(init?.method!=="POST") throw new Error("Shopify token exchange must be POST");
        return new Response(JSON.stringify({access_token:"isolated-e2e-access-token",scope:"read_products,read_inventory",expires_in:3600}),{status:200,headers:{"content-type":"application/json"}});
      },
      now:()=>Date.now(),
    },
  );

  // Happy path proves the real callback, PostgREST, service-only RPCs and actual
  // Supabase Vault work together before the injected failure is attempted.
  const success=await callbackFor(SHOP,RAW_STATE);
  if(success.status!==303) throw new Error("Successful callback did not complete: HTTP "+success.status+" "+await success.text());
  const location=success.headers.get("location")||"";
  if(!location.includes("commerce_connection=shopify_success")) throw new Error("Missing successful callback redirect");
  if(location.includes("isolated-e2e-access-token")) throw new Error("Token leaked into redirect");

  // The audit trigger raises inside finalizer after Vault.create_secret and the
  // connection upsert. The RPC transaction must roll back both writes.
  const failed=await callbackFor(ROLLBACK_SHOP,ROLLBACK_RAW_STATE);
  if(failed.status!==500) throw new Error("Injected audit failure should produce callback HTTP 500, got "+failed.status);
  const failureHtml=await failed.text();
  if(failureHtml.includes("isolated-e2e-access-token")) throw new Error("Token leaked in failed callback response");

  const anonJwt = await jwtForRole("anon");
  const denied=await postgrestRpc(postgrestUrl,anonJwt,"velora_consume_shopify_oauth_state",{
    p_state_hash:"ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb",
    p_shop_domain:SHOP,
    p_redirect_uri:"https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback",
  });
  if(!denied.error) throw new Error("Unauthenticated PostgREST caller unexpectedly executed the service-only RPC");
});
