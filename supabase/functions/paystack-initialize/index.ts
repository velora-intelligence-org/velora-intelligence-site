import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const _secretKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";
const _secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || _secretKeys.default || "";






const allowedOrigins = new Set([
  "https://odorhenry002.github.io",
  "https://velora-intelligence-org.github.io",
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
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeadersFor(req) });
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
    status, headers: { ...corsHeadersFor(req), "Content-Type": "application/json" },
  });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const requestOrigin = req.headers.get("Origin") || "https://velora-intelligence-site.vercel.app";
    if (!allowedOrigins.has(requestOrigin)) return json({ error: "Origin not allowed." }, 403);
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "Please sign in before checkout." }, 401);
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = _publishable;
    const serviceKey = _secret;
    const paystackKey = Deno.env.get("PAYSTACK_SECRET_KEY");
    if (!paystackKey) return json({ error: "Payment service is not configured yet." }, 503);

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false },
    });
    const { data: { user }, error: userError } = await userClient.auth.getUser();
    if (userError || !user?.email) return json({ error: "A verified signed-in account with an email is required." }, 401);

    const body = await req.json();
    const slug = typeof body?.product_slug === "string" ? body.product_slug : "";
    if (!slug || slug.length > 100) return json({ error: "Choose a valid product." }, 400);

    const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } });
    // Published products are readable by authenticated users under the store_products RLS policy.
    // Use the caller's authenticated client for lookup so the catalogue and checkout see the same rows.
    const { data: product, error: productError } = await userClient.from("store_products")
      .select("id,slug,name,amount_kobo,currency_code,is_published")
      .eq("slug", slug).eq("is_published", true).maybeSingle();
    if (productError) {
      console.error("Store product lookup failed:", productError.message);
      return json({ error: "We could not verify this product. Please contact support." }, 500);
    }
    if (!product) {
      console.error("Published store product not found for slug:", slug);
      return json({ error: "This product is not currently available for purchase." }, 404);
    }

    const reference = "VELORA-" + crypto.randomUUID().replaceAll("-", "").toUpperCase();
    const { data: order, error: orderError } = await admin.from("store_orders").insert({
      user_id: user.id,
      product_id: product.id,
      customer_email: user.email,
      amount_kobo: product.amount_kobo,
      currency_code: product.currency_code,
      paystack_reference: reference,
      status: "pending",
    }).select("id").single();
    if (orderError || !order) throw new Error("Could not create a secure order. Please try again.");

    const origin = requestOrigin + (requestOrigin === "https://odorhenry002.github.io" || requestOrigin === "https://velora-intelligence-org.github.io" ? "/velora-intelligence-site" : "");
    const paystackResponse = await fetch("https://api.paystack.co/transaction/initialize", {
      method: "POST",
      headers: { Authorization: "Bearer " + paystackKey, "Content-Type": "application/json" },
      body: JSON.stringify({
        email: user.email,
        amount: product.amount_kobo,
        currency: product.currency_code,
        reference,
        callback_url: origin + "/payment-return.html",
        metadata: { order_id: order.id, product_slug: product.slug, product_name: product.name },
      }),
    });
    const result = await paystackResponse.json();
    if (!paystackResponse.ok || !result.status || !result.data?.authorization_url) {
      await admin.from("store_orders").update({ status: "failed" }).eq("id", order.id);
      throw new Error(result.message || "Paystack could not start checkout.");
    }
    return json({ authorization_url: result.data.authorization_url, reference });
  } catch (error) {
    return json({ error: error instanceof Error ? error.message : "Checkout could not be started." }, 400);
  }
});
