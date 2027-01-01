import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";
const _secretKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";
const _secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || _secretKeys.default || "";


Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") || "";
  const cors = veloraCorsHeaders(origin, "GET, POST, OPTIONS");
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return json({ error: "Origin not allowed" }, 403);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (!["GET","POST"].includes(req.method)) return json({error:"Method not allowed"},405);
  
  const auth = req.headers.get("Authorization") || "";
  const url = Deno.env.get("SUPABASE_URL");
  const anon = _publishable;
  const service = _secret;
  if (!auth.startsWith("Bearer ") || !url || !anon || !service) return json({error:"Sign in or function configuration unavailable."},401);
  try {
    const userClient = createClient(url,anon,{global:{headers:{Authorization:auth}},auth:{persistSession:false}});
    const {data:{user},error:userError}=await userClient.auth.getUser();
    if(userError || !user) return json({error:"Session invalid. Sign in again."},401);
    const admin=createClient(url,service,{auth:{persistSession:false}});
    const {data:members,error:memberError}=await admin.from("organization_members").select("organization_id,role").eq("user_id",user.id).eq("role","owner");
    if(memberError) throw memberError;
    if(!members?.length) return json({error:"Owner access required."},403);
    const orgIds=members.map(x=>x.organization_id);
    const {data:orgs,error:orgError}=await admin.from("organizations").select("id,name").in("id",orgIds).eq("name","VELORA INTELLIGENCE");
    if(orgError) throw orgError;
    if(!orgs?.length) return json({error:"Velora workspace owner access required."},403);

    if(req.method==="GET"){
      const {data:orders,error:ordersError}=await admin.from("store_orders")
        .select("id,product_id,user_id,customer_email,amount_kobo,currency_code,paystack_reference,status,paid_at,created_at,store_products(name,slug,product_type)")
        .order("created_at",{ascending:false}).limit(500);
      if(ordersError) throw ordersError;
      const ids=(orders||[]).map(x=>x.id);
      const {data:fulfilments,error:fulfilError}=ids.length
        ? await admin.from("store_order_fulfilments").select("*").in("order_id",ids)
        : {data:[],error:null};
      if(fulfilError) throw fulfilError;
      return json({orders:orders||[],fulfilments:fulfilments||[],retrieved_at:new Date().toISOString(),
        note:"Paid revenue is counted only from orders whose status is paid after server-side Paystack verification. Pending orders are not revenue."});
    }

    const body=await req.json();
    if(body.action==="reconcile"){
      const orderId=String(body.order_id||"");
      if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(orderId)) return json({error:"Invalid order ID."},400);
      const paystackKey=Deno.env.get("PAYSTACK_SECRET_KEY");
      if(!paystackKey) return json({error:"Paystack verification is not configured."},503);
      const {data:order,error:orderError}=await admin.from("store_orders")
        .select("id,user_id,amount_kobo,currency_code,paystack_reference,status,store_products(product_type)")
        .eq("id",orderId).maybeSingle();
      if(orderError) throw orderError;
      if(!order) return json({error:"Order not found."},404);
      if(order.status!=="pending" && order.status!=="paid") return json({error:"Only pending or already-paid orders can be reconciled."},409);
      if(!/^VELORA-[A-F0-9]{32}$/.test(order.paystack_reference||"")) return json({error:"Order has no valid Paystack reference."},409);
      const verifyResponse=await fetch("https://api.paystack.co/transaction/verify/"+encodeURIComponent(order.paystack_reference),{
        headers:{Authorization:"Bearer "+paystackKey}
      });
      const verification=await verifyResponse.json();
      if(!verifyResponse.ok || !verification?.status || !verification?.data) {
        console.error("Paystack reconciliation request failed:",verification?.message||verifyResponse.status);
        return json({error:"Paystack could not confirm this transaction yet. The order remains unchanged."},502);
      }
      const tx=verification.data;
      if(tx.domain!=="live" || tx.reference!==order.paystack_reference ||
        !Number.isSafeInteger(Number(order.amount_kobo)) ||
        !Number.isSafeInteger(Number(tx.amount)) || Number(tx.amount)!==Number(order.amount_kobo) ||
        !Number.isSafeInteger(Number(tx.id)) || Number(tx.id)<=0 ||
        typeof tx.paid_at!=="string" || !Number.isFinite(Date.parse(tx.paid_at)) ||
        tx.currency!==order.currency_code){
        console.error("Paystack reconciliation details did not match the order.");
        return json({error:"Paystack transaction details do not match this order. No changes were made."},409);
      }
      if(tx.status!=="success"){
        if(["failed","abandoned"].includes(tx.status) && order.status==="pending"){
          const {error:updateError}=await admin.from("store_orders").update({status:"failed",updated_at:new Date().toISOString()})
            .eq("id",order.id).eq("status","pending");
          if(updateError) throw updateError;
        }
        return json({success:true,paid:false,status:tx.status,message:"Paystack reports "+String(tx.status||"an unresolved status")+". No payment was recorded as revenue and delivery remains locked."});
      }
      if(order.status!=="paid"){
        const {data:updated,error:updateError}=await admin.from("store_orders").update({
          status:"paid",paid_at:tx.paid_at,updated_at:new Date().toISOString()
        }).eq("id",order.id).eq("status","pending").select("id").maybeSingle();
        if(updateError) throw updateError;
        if(!updated){
          const {data:latest,error:latestError}=await admin.from("store_orders").select("status").eq("id",order.id).maybeSingle();
          if(latestError) throw latestError;
          if(latest?.status!=="paid") return json({error:"Order status changed during reconciliation. Refresh and check again."},409);
        }
      }
      const transactionId=Number(tx.id);
      const receiptUrl=typeof tx.receipt_url==="string" &&
        /^https:\/\/(?:[^./]+\.)*paystack\.[a-z]{2,}(?:\/[^\s]*)?$/i.test(tx.receipt_url)
        ? tx.receipt_url
        : `https://paystack.com/transactions/${transactionId}`;
      const {error:ledgerError}=await admin.rpc("velora_record_verified_paystack_receipt",{
        p_store_order_id:order.id,
        p_payment_reference:order.paystack_reference,
        p_transaction_id:transactionId,
        p_amount_kobo:Number(order.amount_kobo),
        p_currency:order.currency_code,
        p_paid_at:tx.paid_at,
        p_verification:"server_to_server_success",
        p_evidence_url:receiptUrl,
        p_payload_sha256:null,
        p_signature_timestamp:null
      });
      if(ledgerError){
        console.error("Store admin verified receipt reconciliation failed:",ledgerError.message);
        return json({error:"Payment is verified, but the receipt ledger is pending reconciliation. Retry safely."},500);
      }
      const {error:fulfilmentError}=await admin.from("store_order_fulfilments").upsert({
        order_id:order.id,user_id:order.user_id,
        fulfilment_type:order.store_products?.[0]?.product_type==="digital"?"digital":"service",
        delivery_status:"not_started",
        delivery_summary:"Payment verified against Paystack. Awaiting fulfilment.",
        updated_at:new Date().toISOString()
      },{onConflict:"order_id",ignoreDuplicates:true});
      if(fulfilmentError) throw fulfilmentError;
      return json({success:true,paid:true,status:"success",message:"Paystack confirms successful payment. Velora has marked the order paid and queued fulfilment."});
    }
    const orderId=String(body.order_id||"");
    const status=String(body.delivery_status||"");
    if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(orderId)) return json({error:"Invalid order ID."},400);
    const allowed=["not_started","in_progress","ready_for_delivery","delivered","accepted","cancelled"];
    if(!allowed.includes(status)) return json({error:"Invalid delivery status."},400);
    const {data:order,error:orderError}=await admin.from("store_orders").select("id,user_id,status").eq("id",orderId).maybeSingle();
    if(orderError) throw orderError;
    if(!order) return json({error:"Order not found."},404);
    if(order.status!=="paid") return json({error:"Delivery cannot be marked for an unpaid or unverified order."},409);
    const patch={
      order_id:order.id,user_id:order.user_id,
      fulfilment_type:body.fulfilment_type==="digital"?"digital":"service",
      delivery_status:status,
      delivery_summary:String(body.delivery_summary||"").slice(0,2000)||null,
      delivery_url:String(body.delivery_url||"").slice(0,1000)||null,
      tracking_reference:String(body.tracking_reference||"").slice(0,300)||null,
      due_at:body.due_at||null,
      delivered_at:["delivered","accepted"].includes(status)?new Date().toISOString():null,
      accepted_at:status==="accepted"?new Date().toISOString():null,
      internal_notes:String(body.internal_notes||"").slice(0,4000)||null,
      updated_at:new Date().toISOString()
    };
    if(patch.delivery_url && !/^https:\/\//i.test(patch.delivery_url)) return json({error:"Delivery URL must use HTTPS."},400);
    const {data:fulfilment,error:saveError}=await admin.from("store_order_fulfilments")
      .upsert(patch,{onConflict:"order_id"}).select("*").single();
    if(saveError) throw saveError;
    return json({success:true,fulfilment});
  } catch(e) {
    console.error("Store operations error:",e);
    return json({error:e instanceof Error?e.message:"Store operations failed."},500);
  }
});