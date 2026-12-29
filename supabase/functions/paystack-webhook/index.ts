import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const secretKeys = (() => {
  try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); }
  catch { return {}; }
})();
const serviceKey =
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ||
  Deno.env.get("SUPABASE_SECRET_KEY") ||
  secretKeys.default ||
  "";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204 });
  if (req.method !== "POST") return json({ error: "POST required." }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  if (!supabaseUrl || !serviceKey) {
    console.error("Paystack webhook database credentials are unavailable.");
    return json({ error: "Webhook processing is not configured." }, 503);
  }

  const signature = req.headers.get("paystack-signature") || "";
  if (!signature) {
    return json({ error: "The timestamped Paystack-Signature header is required." }, 401);
  }

  try {
    const rawBytes = new Uint8Array(await req.arrayBuffer());
    if (rawBytes.byteLength === 0 || rawBytes.byteLength > 262144) {
      return json({ error: "Webhook body is empty or exceeds the accepted size." }, 413);
    }

    // Preserve the exact UTF-8 request body. PostgreSQL independently verifies
    // its HMAC-SHA512 signature against the Vault secret before changing data.
    const rawBody = new TextDecoder("utf-8", { fatal: true }).decode(rawBytes);
    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data, error } = await admin.rpc("velora_process_paystack_webhook", {
      p_raw_body: rawBody,
      p_signature: signature,
    });

    if (error) {
      const message = error.message || "";
      console.error("Paystack database verification rejected the webhook:", error.code || "unknown");
      if (message.includes("signing secret is not configured")) {
        return json({ error: "Live Paystack webhook signing secret is not configured in Vault." }, 503);
      }
      if (message.includes("Invalid or expired Paystack webhook signature")) {
        return json({ error: "Invalid or expired Paystack webhook signature." }, 401);
      }
      if (message.includes("does not match")) {
        return json({ error: "Signed Paystack event does not match the store order." }, 409);
      }
      return json({ error: "Paystack payment reconciliation failed; provider retry is safe." }, 500);
    }

    if (data?.ignored === true) {
      return json({ received: true, ignored: true });
    }
    if (data?.paid !== true || !data?.order_id || !data?.user_id) {
      console.error("Paystack database verifier returned an incomplete reconciliation result.");
      return json({ error: "Payment reconciliation result was incomplete." }, 500);
    }

    // Fulfilment is intentionally downstream of the atomic paid-order + receipt
    // transaction. A webhook retry safely repairs this separate delivery queue.
    const { error: fulfilmentError } = await admin.from("store_order_fulfilments").upsert({
      order_id: data.order_id,
      user_id: data.user_id,
      fulfilment_type: data.product_type === "digital" ? "digital" : "service",
      delivery_status: "not_started",
      delivery_summary: "Payment confirmed by a database-verified Paystack webhook. Awaiting manual fulfilment.",
      updated_at: new Date().toISOString(),
    }, { onConflict: "order_id", ignoreDuplicates: true });

    if (fulfilmentError) {
      console.error("Verified payment fulfilment queue write failed:", fulfilmentError.code || "unknown");
      return json({ error: "Payment and revenue receipt are recorded; fulfilment queue retry is pending." }, 500);
    }

    return json({ received: true, paid: true, reference: data.reference });
  } catch (error) {
    if (error instanceof TypeError) {
      return json({ error: "Webhook body must be valid UTF-8." }, 400);
    }
    console.error("Paystack webhook processing failed:", error instanceof Error ? error.name : "unknown");
    return json({ error: "Webhook processing failed; provider retry is safe." }, 500);
  }
});
