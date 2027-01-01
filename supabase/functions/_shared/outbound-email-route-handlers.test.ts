import { createActionDispatcherHandler } from "../velora-action-dispatcher/index.ts";
import { handleEmailAutoSenderRequest, EMAIL_AUTO_SENDER_ORG_ID, EMAIL_AUTO_SENDER_OWNER_ID } from "../velora-email-auto-sender/index.ts";

const userId = "11111111-1111-4111-8111-111111111111";
const prospectId = "22222222-2222-4222-8222-222222222222";
const actionId = "33333333-3333-4333-8333-333333333333";
const email = "sales@example.com";
const baseProspect = {
  id: prospectId, organization_id: "org-test", email,
  contact_basis: "public_business_contact", verification_status: "verified",
  lead_status: "approved_to_contact", source_url: "https://example.com/contact"
};
const basePolicy = {
  email_enabled: true, auto_send_enabled: true, auto_negotiate_enabled: false,
  approval_required_for_external_messages: false, max_auto_emails_per_day: 5
};
function makeAction(status:string, organizationId="org-test") {
  return {
    id: actionId, organization_id: organizationId, status, action_type: "email",
    recipient: email, subject: "Velora test message", message_body: "Mock route test only.",
    risk_level: "low", requires_human_approval: false, executed_at: null,
    approved_by: userId, approved_at: "2026-12-26T00:00:00.000Z", approval_digest: "mock-content-digest",
    payload: { auto_send_category: "business_outreach", prospect_id: prospectId,
      prospect_verified: true, contact_basis: "public_business_contact", prospect_email: email }
  };
}
class FakeQuery {
  op = "select"; payload:any = null; filters = new Map<string,any>(); options:any = null;
  constructor(private db:FakeDb, private table:string) {}
  select(_columns?:string, options?:any) { this.options=options||null; return this; }
  update(value:any) { this.op="update"; this.payload=value; return this; }
  insert(value:any) { this.op="insert"; this.payload=value; return this; }
  eq(k:string,v:any) { this.filters.set(k,v); return this; }
  neq(k:string,v:any) { this.filters.set("neq:"+k,v); return this; }
  is(k:string,v:any) { this.filters.set(k,v); return this; }
  gte(k:string,v:any) { this.filters.set("gte:"+k,v); return this; }
  or(v:string) { this.filters.set("or",v); return this; }
  order(_k:string,_v?:any) { return this; }
  limit(_n:number) { return this; }
  not(_k:string,_op:string,_v:any) { return this; }
  maybeSingle() { return Promise.resolve(this.db.resolve(this,"maybeSingle")); }
  single() { return Promise.resolve(this.db.resolve(this,"single")); }
  then(resolve:any,reject:any) { return Promise.resolve(this.db.resolve(this,"await")).then(resolve,reject); }
}
class FakeDb {
  action:any; prospect:any; suppression:any; suppressionError:boolean; prospectError:boolean;
  policy:any; ownerId:string; organizationId:string; connection:any; autoClaimAllowed:boolean;
  constructor(opts:any={}) {
    this.organizationId=opts.organizationId||"org-test";
    this.ownerId=opts.ownerId||userId;
    this.action=opts.action||makeAction(opts.actionStatus||"approved",this.organizationId);
    this.prospect=opts.prospect===undefined?{...baseProspect,organization_id:this.organizationId}:opts.prospect;
    this.suppression=opts.suppression||null;
    this.suppressionError=opts.suppressionError===true;
    this.prospectError=opts.prospectError===true;
    this.policy=opts.policy||{...basePolicy};
    this.connection=opts.connection||null;
    this.autoClaimAllowed=opts.autoClaimAllowed!==false;
  }
  from(table:string) { return new FakeQuery(this,table); }
  async rpc(name:string,args:any):Promise<any> {
    if(name==="velora_verify_action_approval") {
      const ok=this.action.id===args.p_action_id && this.action.status==="approved" &&
        this.action.approved_by===this.ownerId && !!this.action.approved_at && !!this.action.approval_digest;
      return {data:ok,error:null};
    }
    if(name==="velora_claim_approved_email_action") {
      if(this.action.id!==args.p_action_id || this.action.status!=="approved" || this.action.executed_at!==null)
        return {data:false,error:null};
      this.action.status="sending";
      return {data:true,error:null};
    }
    if(name==="velora_claim_auto_email_action") {
      if(!this.autoClaimAllowed || this.action.id!==args.p_action_id || this.action.status!=="queued") return {data:false,error:null};
      this.action.status="sending";
      return {data:true,error:null};
    }
    if(name==="velora_finalize_action_email_send" || name==="velora_finalize_auto_email_send") {
      if(this.action.id!==args.p_action_id || this.action.status!=="sending" || this.action.executed_at!==null)
        return {data:null,error:{message:"action not claimable"}};
      this.action.status="executed";
      this.action.executed_at="2026-12-26T00:01:00.000Z";
      this.action.result={provider:"gmail",provider_message_id:args.p_provider_message_id,thread_id:args.p_thread_id};
      return {data:this.action.result,error:null};
    }
    throw new Error("unexpected RPC "+name);
  }
  resolve(q:FakeQuery,terminal:string):any {
    const f=q.filters;
    if(q.table==="organizations") return {data:{id:f.get("id")||this.organizationId,owner_id:this.ownerId},error:null};
    if(q.table==="velora_communication_policies") return {data:this.policy,error:null};
    if(q.table==="velora_email_suppressions") return this.suppressionError?{data:null,error:{message:"mock suppression lookup failure"}}:{data:this.suppression,error:null};
    if(q.table==="global_sales_prospects") return this.prospectError?{data:null,error:{message:"mock prospect lookup failure"}}:{data:this.prospect,error:null};
    if(q.table==="velora_gmail_connections") return {data:this.connection,error:this.connection?null:{message:"mock Gmail connection missing"}};
    if(q.table==="velora_action_audit") {
      if(q.op==="select") return {count:0,error:null};
      return {data:null,error:null};
    }
    if(q.table==="velora_action_requests") {
      if(q.op==="select") {
        if(terminal==="await") return {data:this.action.status===f.get("status")?[{...this.action}]:[],error:null};
        return {data:this.action.id===f.get("id")?{...this.action}:null,error:null};
      }
      if(q.op==="update") {
        if(f.get("id")!==this.action.id) return {data:null,error:null};
        const expected=f.get("status");
        if(expected && this.action.status!==expected) return {data:null,error:null};
        if(f.has("executed_at") && this.action.executed_at!==null) return {data:null,error:null};
        Object.assign(this.action,q.payload);
        return terminal==="maybeSingle"||terminal==="single"?{data:{id:this.action.id},error:null}:{data:null,error:null};
      }
    }
    return {data:null,error:null};
  }
}
function b64(bytes:Uint8Array) {
  let raw=""; for(const byte of bytes) raw+=String.fromCharCode(byte); return btoa(raw);
}
async function encryptedConnection() {
  const rawKey=crypto.getRandomValues(new Uint8Array(32));
  const iv=crypto.getRandomValues(new Uint8Array(12));
  const key=await crypto.subtle.importKey("raw",rawKey,{name:"AES-GCM"},false,["encrypt"]);
  const cipher=await crypto.subtle.encrypt({name:"AES-GCM",iv},key,new TextEncoder().encode("mock-refresh-token"));
  return {keyText:b64(rawKey),connection:{id:"connection-test",email:"odorhenry56@gmail.com",connection_status:"connected",refresh_token_iv:b64(iv),refresh_token_ciphertext:b64(new Uint8Array(cipher))}};
}
function mockRuntime(db:FakeDb, keyText:string, emailPause="false") {
  const urls:string[]=[];
  const env=(key:string)=>({
    SUPABASE_URL:"https://mock.supabase.co",SUPABASE_ANON_KEY:"mock-anon",
    SUPABASE_SERVICE_ROLE_KEY:"mock-service",GOOGLE_CLIENT_ID:"mock-client",
    GOOGLE_CLIENT_SECRET:"mock-secret",GMAIL_TOKEN_ENCRYPTION_KEY:keyText,
    VELORA_EMAIL_AUTOMATION_PAUSED:emailPause
  } as Record<string,string>)[key]||"";
  const fetcher=async(input:any,_init?:any)=>{
    const url=String(input); urls.push(url);
    if(url==="https://oauth2.googleapis.com/token") return new Response(JSON.stringify({access_token:"mock-access"}),{status:200,headers:{"Content-Type":"application/json"}});
    if(url==="https://gmail.googleapis.com/gmail/v1/users/me/messages/send") return new Response(JSON.stringify({id:"mock-message-id",threadId:"mock-thread-id"}),{status:200,headers:{"Content-Type":"application/json"}});
    return new Response(JSON.stringify({error:"unexpected mock URL"}),{status:500,headers:{"Content-Type":"application/json"}});
  };
  const createClient=(_url:string,key:string,_opts?:any)=>key==="mock-anon"?{auth:{getUser:async()=>({data:{user:{id:userId}},error:null})}}:db;
  return {runtime:{createClient,env,fetch:fetcher},env,fetcher,urls};
}
function request(body:any,origin="https://velora-intelligence-site.vercel.app") {
  return new Request("https://edge.test/functions/v1/dispatcher",{method:"POST",headers:{Origin:origin,Authorization:"Bearer mock-user-token","Content-Type":"application/json"},body:JSON.stringify(body)});
}
async function runDispatcher(opts:any={}) {
  const {keyText,connection}=await encryptedConnection();
  const db=new FakeDb({...opts,connection});
  const mock=mockRuntime(db,keyText);
  const handler=createActionDispatcherHandler(mock.runtime as any);
  const response=await handler(request({mode:"email_send",action_id:actionId}));
  return {response,body:await response.json(),db,urls:mock.urls};
}
async function runSender(opts:any={}) {
  const {keyText,connection}=await encryptedConnection();
  const db=new FakeDb({...opts,organizationId:EMAIL_AUTO_SENDER_ORG_ID,ownerId:EMAIL_AUTO_SENDER_OWNER_ID,action:opts.action||makeAction(opts.actionStatus||"queued",EMAIL_AUTO_SENDER_ORG_ID),connection});
  const mock=mockRuntime(db,keyText,opts.emailPause??"false");
  const response=await handleEmailAutoSenderRequest(request({organization_id:EMAIL_AUTO_SENDER_ORG_ID}),{supabaseAdmin:db},{env:mock.env,fetch:mock.fetcher});
  return {response,body:await response.json(),db,urls:mock.urls};
}
const blockedCases=[
  ["active suppression",{suppression:{id:"s1",reason:"unsubscribe",hold_until:null}}],
  ["suppression lookup failure",{suppressionError:true}],
  ["missing prospect",{prospect:null}],
  ["unverified prospect",{prospect:{...baseProspect,verification_status:"unverified"}}],
  ["prospect not approved",{prospect:{...baseProspect,lead_status:"qualified"}}],
  ["do-not-contact prospect",{prospect:{...baseProspect,lead_status:"do_not_contact"}}]
];
for(const [name,opts] of blockedCases) {
  Deno.test("dispatcher HTTP route never invokes Gmail for "+name,async()=>{
    const {response,urls}=await runDispatcher(opts);
    if(response.status!==409||urls.length!==0)throw new Error(name+" reached provider: status="+response.status+" urls="+urls.join(","));
  });
  Deno.test("scheduled sender HTTP route never invokes Gmail for "+name,async()=>{
    const {response,body,urls}=await runSender(opts);
    if(response.status!==200||body.sent!==0||urls.length!==0)throw new Error(name+" reached provider: "+JSON.stringify({status:response.status,body,urls}));
  });
}
Deno.test("dispatcher HTTP route blocks an action already claimed by another worker",async()=>{
  const {response,urls}=await runDispatcher({action:makeAction("sending")});
  if(response.status!==409||urls.length!==0)throw new Error("claimed action reached Gmail");
});
Deno.test("scheduled sender HTTP route skips an action already claimed by another worker",async()=>{
  const {response,body,urls}=await runSender({action:makeAction("sending",EMAIL_AUTO_SENDER_ORG_ID)});
  if(response.status!==200||body.sent!==0||urls.length!==0)throw new Error("claimed action reached Gmail");
});
Deno.test("scheduled sender requires the server-side enqueue authorization RPC",async()=>{
  const {response,body,urls}=await runSender({autoClaimAllowed:false});
  if(response.status!==200||body.sent!==0||urls.length!==0)throw new Error("unauthorized queued action reached Gmail");
});
Deno.test("dispatcher HTTP route invokes only mocked Gmail for one approved action",async()=>{
  const {response,body,db,urls}=await runDispatcher();
  const sends=urls.filter(url=>url==="https://gmail.googleapis.com/gmail/v1/users/me/messages/send").length;
  if(response.status!==200||!body.ok||sends!==1||urls.some(url=>!url.startsWith("https://oauth2.googleapis.com/")&&!url.startsWith("https://gmail.googleapis.com/"))||db.action.status!=="executed")throw new Error("approved dispatcher route did not finalize through mock provider: "+JSON.stringify({status:response.status,body,urls,statusAfter:db.action.status}));
});
Deno.test("scheduled sender HTTP route invokes only mocked Gmail for one approved queued action",async()=>{
  const {response,body,db,urls}=await runSender();
  const sends=urls.filter(url=>url==="https://gmail.googleapis.com/gmail/v1/users/me/messages/send").length;
  if(response.status!==200||body.sent!==1||sends!==1||urls.some(url=>!url.startsWith("https://oauth2.googleapis.com/")&&!url.startsWith("https://gmail.googleapis.com/"))||db.action.status!=="executed")throw new Error("scheduled sender route did not finalize through mock provider: "+JSON.stringify({status:response.status,body,urls,statusAfter:db.action.status}));
});
Deno.test("dispatcher concurrent HTTP workers can invoke Gmail only once",async()=>{
  const {keyText,connection}=await encryptedConnection();
  const db=new FakeDb({connection});
  const mock=mockRuntime(db,keyText);
  const handler=createActionDispatcherHandler(mock.runtime as any);
  const results=await Promise.all([handler(request({mode:"email_send",action_id:actionId})),handler(request({mode:"email_send",action_id:actionId}))]);
  const sends=mock.urls.filter(url=>url==="https://gmail.googleapis.com/gmail/v1/users/me/messages/send").length;
  if(sends!==1||results.filter(r=>r.status===200).length!==1)throw new Error("concurrent dispatcher routes sent more than once: "+JSON.stringify({sends,statuses:results.map(r=>r.status)}));
});
Deno.test("scheduled sender concurrent HTTP workers can invoke Gmail only once",async()=>{
  const {keyText,connection}=await encryptedConnection();
  const db=new FakeDb({organizationId:EMAIL_AUTO_SENDER_ORG_ID,ownerId:EMAIL_AUTO_SENDER_OWNER_ID,action:makeAction("queued",EMAIL_AUTO_SENDER_ORG_ID),connection});
  const mock=mockRuntime(db,keyText);
  const invoke=()=>handleEmailAutoSenderRequest(request({organization_id:EMAIL_AUTO_SENDER_ORG_ID}),{supabaseAdmin:db},{env:mock.env,fetch:mock.fetcher});
  const results=await Promise.all([invoke(),invoke()]);
  const bodies=await Promise.all(results.map(r=>r.json()));
  const sends=mock.urls.filter(url=>url==="https://gmail.googleapis.com/gmail/v1/users/me/messages/send").length;
  if(sends!==1||bodies.reduce((n,b)=>n+(b.sent||0),0)!==1)throw new Error("concurrent scheduled sender routes sent more than once: "+JSON.stringify({sends,bodies}));
});
Deno.test("scheduled sender remains paused without an explicit release",async()=>{
  const {keyText,connection}=await encryptedConnection();
  const db=new FakeDb({organizationId:EMAIL_AUTO_SENDER_ORG_ID,ownerId:EMAIL_AUTO_SENDER_OWNER_ID,action:makeAction("queued",EMAIL_AUTO_SENDER_ORG_ID),connection});
  const mock=mockRuntime(db,keyText,"true");
  const response=await handleEmailAutoSenderRequest(request({organization_id:EMAIL_AUTO_SENDER_ORG_ID}),{supabaseAdmin:db},{env:mock.env,fetch:mock.fetcher});
  const body=await response.json();
  if(response.status!==200||body.paused!==true||mock.urls.length!==0)throw new Error("paused sender reached provider work: "+JSON.stringify({status:response.status,body,urls:mock.urls}));
});
Deno.test("dispatcher allows only the configured organization Pages origin",async()=>{
  const {keyText,connection}=await encryptedConnection();
  const db=new FakeDb({connection});
  const mock=mockRuntime(db,keyText);
  const handler=createActionDispatcherHandler(mock.runtime as any);
  const response=await handler(request({mode:"unknown",action_id:actionId},"https://velora-intelligence-org.github.io"));
  if(response.status!==400||response.headers.get("Access-Control-Allow-Origin")!=="https://velora-intelligence-org.github.io"||mock.urls.length!==0)
    throw new Error("organization Pages origin was not handled safely: "+JSON.stringify({status:response.status,origin:response.headers.get("Access-Control-Allow-Origin"),urls:mock.urls}));
});
Deno.test("dispatcher rejects unknown CORS origins before provider work",async()=>{
  const {keyText,connection}=await encryptedConnection();
  const db=new FakeDb({connection});
  const mock=mockRuntime(db,keyText);
  const handler=createActionDispatcherHandler(mock.runtime as any);
  const response=await handler(request({mode:"email_send",action_id:actionId},"https://untrusted.example"));
  if(response.status!==403||mock.urls.length!==0)throw new Error("untrusted CORS origin reached dispatcher work");
});
