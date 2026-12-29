import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const publishableKeys = (() => {
  try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); }
  catch { return {}; }
})();
const publishableKey =
  Deno.env.get("SUPABASE_ANON_KEY") ||
  Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ||
  publishableKeys.default ||
  "";

const allowedOrigins = new Set([
  "https://velora-intelligence-site.vercel.app",
  "https://velora-intelligence-site.netlify.app",
  "https://velora-intelligence-org.github.io",
  "https://odorhenry002.github.io",
]);
const corsHeadersFor = (req: Request) => {
  const origin = req.headers.get("Origin") || "";
  return {
    "Access-Control-Allow-Origin": allowedOrigins.has(origin) ? origin : "null",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
};

Deno.serve(async (req: Request) => {
  const cors = corsHeadersFor(req);
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
    });

  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST required." }, 405);

  const origin = req.headers.get("Origin") || "";
  if (!allowedOrigins.has(origin)) return json({ error: "Origin not allowed." }, 403);

  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) {
    return json({ error: "Sign in to check this order." }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  if (!supabaseUrl || !publishableKey) {
    return json({ error: "Order status is temporarily unavailable." }, 503);
  }

  try {
    const userClient = createClient(supabaseUrl, publishableKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: { user }, error: userError } = await userClient.auth.getUser();
    if (userError || !user) return json({ error: "Your session is invalid. Sign in again." }, 401);

    const body = await req.json().catch(() => ({}));
    const reference = typeof body?.reference === "string" ? body.reference : "";
    if (!/^VELORA-[A-F0-9]{32}$/.test(reference)) {
      return json({ error: "Invalid payment reference." }, 400);
    }

    // This endpoint is intentionally read-only. A browser redirect or a
    // server-to-server API response from a shared Edge Function cannot mark an
    // order paid; only the database-verified, timestamped Paystack webhook can.
    const { data: order, error: orderError } = await userClient.rpc(
      "velora_get_customer_order_status",
      { p_reference: reference },
    );

    if (orderError) {
      console.error("Read-only order status RPC failed:", orderError.code || "unknown");
      return json({ error: "Order status is temporarily unavailable." }, 503);
    }
    if (!order?.found) {
      return json({ error: "Order not found for this account." }, 404);
    }

    if (order.paid === true && order.status === "paid") {
      return json({
        paid: true,
        status: "paid",
        reference,
        paid_at: order.paid_at,
        message: "Paystack payment has been confirmed by the signed webhook and reconciled to a verified revenue receipt. Your order is paid.",
      });
    }

    if (order.status === "reconciliation_pending") {
      return json({
        paid: false,
        status: "reconciliation_pending",
        reference,
        message: "This order is marked paid but its provider-signed revenue receipt is not reconciled. Do not pay again; contact support with your reference while the signed webhook is recovered.",
      });
    }

    if (order.status === "failed") {
      return json({
        paid: false,
        status: "failed",
        reference,
        message: "This order is marked failed. If Paystack showed a successful payment, do not pay again; contact support with your reference while the signed provider event is reconciled.",
      });
    }

    return json({
      paid: false,
      status: order.status,
      reference,
      message: "Payment return received. Velora is waiting for a valid signed Paystack webhook before marking this order paid. Do not pay again; refresh this page shortly.",
    });
  } catch (error) {
    console.error("Read-only Paystack order status check failed:", error instanceof Error ? error.name : "unknown");
    return json({ error: "Order status could not be checked. Please retry shortly." }, 500);
  }
});
