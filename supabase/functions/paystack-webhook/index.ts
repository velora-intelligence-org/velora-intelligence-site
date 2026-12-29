import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const _secretKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const _secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || _secretKeys.default || "";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

function bytesToBase64(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary);
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  if (!supabaseUrl || !_secret) {
    console.error("Paystack webhook database verifier configuration is missing.");
    return json({ error: "Webhook is not configured." }, 503);
  }

  try {
    // Preserve the exact bytes Paystack signed. Never parse and re-serialize before verification.
    const rawBytes = new Uint8Array(await req.arrayBuffer());
    if (rawBytes.length === 0 || rawBytes.length > 100_000) {
      return json({ error: "Invalid webhook body size." }, 400);
    }

    const signature = req.headers.get("paystack-signature") || "";
    if (!signature) {
      // Do not fall back to X-Paystack-Signature: its shared API key is available
      // to other Edge Functions and cannot serve as an isolated verifier secret.
      return json({ error: "Missing modern Paystack-Signature. Configure a webhook signing secret." }, 401);
    }

    const admin = createClient(supabaseUrl, _secret, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data, error } = await admin.rpc("velora_process_paystack_webhook", {
      p_raw_body_base64: bytesToBase64(rawBytes),
      p_signature: signature,
    });

    if (error) {
      console.error("Paystack database verifier RPC failed:", error.message);
      return json({ error: "Payment verification is temporarily unavailable." }, 503);
    }

    const result = data as {
      ok?: boolean;
      http_status?: number;
      code?: string;
      reason?: string;
      received?: boolean;
      ignored?: boolean;
      processed?: boolean;
      already_processed?: boolean;
      paid?: boolean;
      reference?: string;
    } | null;

    if (!result || typeof result !== "object" || typeof result.http_status !== "number") {
      console.error("Paystack database verifier returned an invalid response.");
      return json({ error: "Payment verification returned an invalid response." }, 503);
    }

    if (result.ok !== true) {
      return json({ error: result.code || "Payment verification failed." }, result.http_status);
    }

    return json({
      received: result.received === true,
      ignored: result.ignored === true,
      processed: result.processed === true,
      already_processed: result.already_processed === true,
      paid: result.paid === true,
      reason: result.reason,
      reference: result.reference,
    }, result.http_status);
  } catch (error) {
    console.error("Paystack webhook handler failed:", error instanceof Error ? error.message : "unknown error");
    return json({ error: "Webhook processing failed." }, 500);
  }
});
