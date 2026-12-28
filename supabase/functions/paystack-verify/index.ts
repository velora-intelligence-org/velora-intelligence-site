import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const secretKeys = (() => {
  try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); }
  catch { return {}; }
})();
const publishableKeys = (() => {
  try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); }
  catch { return {}; }
})();
const publishableKey =
  Deno.env.get("SUPABASE_ANON_KEY") ||
  Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ||
  publishableKeys.default ||
  "";
const serviceKey =
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ||
  Deno.env.get("SUPABASE_SECRET_KEY") ||
  secretKeys.default ||
  "";

const allowedOrigins = new Set([
  "https://odorhenry002.github.io",
  "https://velora-intelligence-site.vercel.app",
  "https://velora-intelligence-site.netlify.app",
]);
const corsHeadersFor = (req: Request) => {
  const origin = req.headers.get("Origin") || "";
  return {
    "Access-Control-Allow-Origin": allowedOrigins.has(origin) ? origin : "https://velora-intelligence-site.vercel.app",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
};

Deno.serve(async (req: Request) => {
  const corsHeaders = corsHeadersFor(req);
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);

  try {
    const requestOrigin = req.headers.get("Origin") || "https://velora-intelligence-site.vercel.app";
    if (!allowedOrigins.has(requestOrigin)) return json({ error: "Origin not allowed." }, 403);
    const authorization = req.headers.get("Authorization") || "";
    if (!authorization.startsWith("Bearer ")) {
      return json({ error: "Sign in to verify this order." }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const paystackKey = Deno.env.get("PAYSTACK_SECRET_KEY");
    if (!supabaseUrl || !publishableKey || !serviceKey || !paystackKey) {
      return json({ error: "Payment verification is not configured." }, 503);
    }

    const userClient = createClient(supabaseUrl, publishableKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false },
    });
    const { data: { user }, error: userError } = await userClient.auth.getUser();
    if (userError || !user) {
      return json({ error: "Your session is invalid. Sign in again." }, 401);
    }

    const body = await req.json().catch(() => ({}));
    const reference = typeof body?.reference === "string" ? body.reference : "";
    if (!/^VELORA-[A-F0-9]{32}$/.test(reference)) {
      return json({ error: "Invalid payment reference." }, 400);
    }

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false },
    });
    const { data: order, error: orderError } = await admin
      .from("store_orders")
      .select("id,user_id,amount_kobo,currency_code,paystack_reference,status,store_products(product_type)")
      .eq("paystack_reference", reference)
      .eq("user_id", user.id)
      .maybeSingle();

    if (orderError || !order) {
      return json({ error: "Order not found for this account." }, 404);
    }

    const response = await fetch(
      "https://api.paystack.co/transaction/verify/" + encodeURIComponent(reference),
      { headers: { Authorization: "Bearer " + paystackKey } },
    );
    const verified = await response.json().catch(() => null);
    const tx = verified?.data;

    // A browser redirect is never proof of payment. Only an exact, successful,
    // LIVE Paystack transaction matching this user's order can unlock delivery.
    const matchesPaidOrder =
      response.ok &&
      verified?.status === true &&
      tx?.status === "success" &&
      tx?.domain === "live" &&
      tx?.reference === order.paystack_reference &&
      Number.isSafeInteger(Number(tx?.amount)) &&
      Number(tx.amount) === Number(order.amount_kobo) &&
      tx?.currency === order.currency_code;

    if (!matchesPaidOrder) {
      return json({
        status: order.status,
        paid: order.status === "paid",
        message: "Paystack has not confirmed a matching successful live payment. Your order remains unpaid.",
      });
    }

    const paidAt = tx.paid_at || new Date().toISOString();
    if (order.status !== "paid") {
      const { data: updated, error: updateError } = await admin
        .from("store_orders")
        .update({
          status: "paid",
          paid_at: paidAt,
          updated_at: new Date().toISOString(),
        })
        .eq("id", order.id)
        .neq("status", "paid")
        .select("id")
        .maybeSingle();

      if (updateError) {
        console.error("Verified payment order update failed:", updateError.message);
        return json({ error: "Payment is verified, but the order update is pending. Contact support with your reference." }, 500);
      }
      if (!updated) {
        const { data: latest, error: latestError } = await admin
          .from("store_orders")
          .select("status")
          .eq("id", order.id)
          .maybeSingle();
        if (latestError || latest?.status !== "paid") {
          return json({ error: "Payment is verified, but the order status could not be confirmed. Contact support with your reference." }, 500);
        }
      }
    }

    const fractionDigits = new Intl.NumberFormat("en", {
      style: "currency",
      currency: order.currency_code,
    }).resolvedOptions().maximumFractionDigits ?? 2;
    const majorAmount = Number(tx.amount) / (10 ** fractionDigits);
    if (!Number.isFinite(majorAmount) || majorAmount <= 0) {
      return json({ error: "Verified payment amount could not be reconciled." }, 409);
    }

    // Promote only a matching reported row for this order. If another request
    // has already promoted or inserted the verified row, the final read below
    // confirms the same immutable provider evidence without overwriting it.
    const receiptPayload = {
      organization_id: "fe577b61-ce5a-4a47-9663-32cf9a19b2d7",
      created_by: order.user_id,
      store_order_id: order.id,
      entry_type: "receipt",
      title: "Velora Store order payment",
      amount: majorAmount,
      currency_code: order.currency_code,
      status: "verified",
      event_date: paidAt.slice(0, 10),
      payment_reference: reference,
      evidence_notes: JSON.stringify({
        provider: "Paystack",
        verification: "server_to_server_success",
        paystack_domain: tx.domain,
        transaction_id: tx.id ?? null,
        amount_minor: tx.amount,
        amount_major: majorAmount,
        currency: tx.currency,
        channel: tx.channel ?? null,
        paid_at: paidAt,
      }),
      verified_at: paidAt,
      verified_by: null,
      updated_at: new Date().toISOString(),
    };

    const { data: promotedReceipt, error: promotionError } = await admin
      .from("global_revenue_ledger")
      .update(receiptPayload)
      .eq("organization_id", receiptPayload.organization_id)
      .eq("store_order_id", order.id)
      .eq("entry_type", "receipt")
      .eq("status", "reported")
      .eq("created_by", order.user_id)
      .eq("payment_reference", reference)
      .eq("amount", majorAmount)
      .eq("currency_code", order.currency_code)
      .select("id")
      .maybeSingle();

    if (promotionError) {
      console.error("Reported receipt promotion failed:", promotionError.message);
      return json({ error: "Payment is verified, but revenue reconciliation is pending. Contact support with your reference." }, 500);
    }

    if (!promotedReceipt) {
      const { error: insertError } = await admin.from("global_revenue_ledger").upsert(receiptPayload, {
        onConflict: "organization_id,store_order_id",
        ignoreDuplicates: true,
      });
      if (insertError) {
        console.error("Verified payment ledger write failed:", insertError.message);
        return json({ error: "Payment is verified, but revenue reconciliation is pending. Contact support with your reference." }, 500);
      }
    }

    const { data: reconciledReceipt, error: reconcileError } = await admin
      .from("global_revenue_ledger")
      .select("id,created_by,entry_type,status,amount,currency_code,payment_reference,store_order_id,evidence_notes")
      .eq("organization_id", receiptPayload.organization_id)
      .eq("store_order_id", order.id)
      .maybeSingle();

    if (reconcileError || !reconciledReceipt) {
      console.error("Verified payment ledger reconciliation lookup failed:", reconcileError?.message);
      return json({ error: "Payment is verified, but revenue reconciliation could not be confirmed. Contact support with your reference." }, 500);
    }

    let persistedEvidence: Record<string, unknown> = {};
    try {
      persistedEvidence = JSON.parse(reconciledReceipt.evidence_notes || "{}");
    } catch {
      persistedEvidence = {};
    }
    const receiptMatches =
      reconciledReceipt.created_by === order.user_id &&
      reconciledReceipt.entry_type === "receipt" &&
      reconciledReceipt.status === "verified" &&
      Number(reconciledReceipt.amount) === majorAmount &&
      reconciledReceipt.currency_code === order.currency_code &&
      reconciledReceipt.payment_reference === reference &&
      reconciledReceipt.store_order_id === order.id &&
      persistedEvidence.provider === "Paystack" &&
      persistedEvidence.verification === "server_to_server_success" &&
      persistedEvidence.paystack_domain === "live" &&
      String(persistedEvidence.transaction_id) === String(tx.id) &&
      Number(persistedEvidence.amount_minor) === Number(tx.amount) &&
      Number(persistedEvidence.amount_major) === majorAmount &&
      persistedEvidence.currency === order.currency_code;

    if (!receiptMatches) {
      console.error("Verified payment did not reconcile to the exact persisted receipt:", reference);
      return json({ error: "Payment is verified, but the revenue ledger contains a conflicting receipt. Contact support with your reference." }, 409);
    }

    const productRelation = Array.isArray(order.store_products)
      ? order.store_products[0]
      : order.store_products;
    const { error: fulfilmentError } = await admin.from("store_order_fulfilments").upsert({
      order_id: order.id,
      user_id: order.user_id,
      fulfilment_type: productRelation?.product_type === "digital" ? "digital" : "service",
      delivery_status: "not_started",
      delivery_summary: "Payment verified by Paystack. Awaiting fulfilment.",
      updated_at: new Date().toISOString(),
    }, { onConflict: "order_id", ignoreDuplicates: true });
    if (fulfilmentError) {
      console.error("Verified payment fulfilment queue write failed:", fulfilmentError.message);
      return json({ error: "Payment is verified, but the delivery queue could not be updated. Contact support with your reference." }, 500);
    }

    return json({
      status: "paid",
      paid: true,
      reference,
      message: "Live payment confirmed by Paystack. Your verified order is now available in My Downloads.",
    });
  } catch (error) {
    console.error("Paystack verification error:", error);
    return json({
      error: error instanceof Error ? error.message : "Could not verify payment.",
    }, 400);
  }
});
