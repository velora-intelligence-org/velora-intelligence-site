import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const _secretKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";
const _secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || _secretKeys.default || "";






const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

function safeEqualHex(a: string, b: string): boolean {
  if (!/^[0-9a-f]{128}$/i.test(a) || !/^[0-9a-f]{128}$/i.test(b)) return false;
  const left = a.toLowerCase();
  const right = b.toLowerCase();
  let diff = 0;
  for (let i = 0; i < 128; i++) diff |= left.charCodeAt(i) ^ right.charCodeAt(i);
  return diff === 0;
}

async function hmacSha512Hex(secret: string, message: Uint8Array): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw", enc.encode(secret), { name: "HMAC", hash: "SHA-512" }, false, ["sign"],
  );
  const signature = new Uint8Array(await crypto.subtle.sign("HMAC", key, message));
  return Array.from(signature, (b) => b.toString(16).padStart(2, "0")).join("");
}

async function validPaystackSignature(rawBody: Uint8Array, header: string, secret: string): Promise<boolean> {
  const parts = header.split(",");
  let timestamp = "";
  const signatures: string[] = [];
  for (const part of parts) {
    const trimmed = part.trim();
    if (trimmed.startsWith("t=")) timestamp = trimmed.slice(2);
    if (trimmed.startsWith("v1=")) {
      const value = trimmed.slice(3);
      const colon = value.indexOf(":");
      if (colon > 0) signatures.push(value.slice(colon + 1));
    }
  }
  if (!/^\d{10}$/.test(timestamp)) return false;
  const age = Math.abs(Math.floor(Date.now() / 1000) - Number(timestamp));
  if (age > 300 || signatures.length === 0) return false;
  const prefix = new TextEncoder().encode(timestamp + ".");
  const message = new Uint8Array(prefix.length + rawBody.length);
  message.set(prefix, 0);
  message.set(rawBody, prefix.length);
  const expected = await hmacSha512Hex(secret, message);
  return signatures.some((candidate) => safeEqualHex(expected, candidate));
}

async function sha256Hex(rawBody: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", rawBody);
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

function paystackEvidenceUrl(tx: Record<string, unknown>): string {
  const receiptUrl = typeof tx.receipt_url === "string" ? tx.receipt_url : "";
  if (/^https:\/\/(?:[^./]+\.)*paystack\.[a-z]{2,}(?:\/[^\\s]*)?$/i.test(receiptUrl)) return receiptUrl;
  const transactionId = typeof tx.id === "number" ? tx.id : null;
  return transactionId ? `https://paystack.com/transactions/${transactionId}` : "https://paystack.com";
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const signingSecret = Deno.env.get("PAYSTACK_LIVE_WEBHOOK_SECRET") || Deno.env.get("PAYSTACK_WEBHOOK_SECRET");
    const paystackKey = Deno.env.get("PAYSTACK_SECRET_KEY");
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = _secret;

    if (!paystackKey || !supabaseUrl || !serviceKey) {
      console.error("Webhook configuration missing.");
      return json({ error: "Webhook is not configured." }, 503);
    }

    const rawBytes = new Uint8Array(await req.arrayBuffer());
    const rawBody = new TextDecoder().decode(rawBytes);
    const signature = req.headers.get("paystack-signature") || "";
    let signatureValid = false;
    let signatureTimestamp: string | null = null;

    if (signature) {
      if (!signingSecret) {
        console.error("Live Paystack webhook signing secret is missing.");
        return json({ error: "Webhook signing secret is not configured." }, 503);
      }
      signatureValid = await validPaystackSignature(rawBytes, signature, signingSecret);
      const timestampPart = signature.split(",").map((part) => part.trim()).find((part) => /^t=\d{10}$/.test(part));
      signatureTimestamp = timestampPart ? new Date(Number(timestampPart.slice(2)) * 1000).toISOString() : null;
    }

    if (!signatureValid) return json({ error: "Invalid webhook signature." }, 401);

    const event = JSON.parse(rawBody);
    if (event?.event !== "charge.success") {
      return json({ received: true, ignored: true });
    }

    const reference = event?.data?.reference;
    if (typeof reference !== "string" || !/^VELORA-[A-F0-9]{32}$/.test(reference)) {
      return json({ received: true, ignored: true });
    }

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false },
    });

    const { data: order, error: orderError } = await admin
      .from("store_orders")
      .select("id,user_id,amount_kobo,currency_code,paystack_reference,status,store_products(product_type)")
      .eq("paystack_reference", reference)
      .maybeSingle();

    if (orderError) {
      console.error("Webhook order lookup failed:", orderError.message);
      return json({ error: "Order lookup failed." }, 500);
    }
    if (!order) return json({ received: true, ignored: true });

    const verifyResponse = await fetch(
      "https://api.paystack.co/transaction/verify/" + encodeURIComponent(reference),
      { headers: { Authorization: "Bearer " + paystackKey } },
    );
    const verification = await verifyResponse.json();
    const tx = verification?.data;

    if (
      !verifyResponse.ok ||
      !verification?.status ||
      tx?.status !== "success" ||
      tx?.domain !== "live" ||
      tx?.reference !== order.paystack_reference ||
      !Number.isSafeInteger(Number(order.amount_kobo)) ||
      !Number.isSafeInteger(Number(tx?.amount)) ||
      Number(tx.amount) !== Number(order.amount_kobo) ||
      !Number.isSafeInteger(Number(tx?.id)) || Number(tx.id) <= 0 ||
      typeof tx?.paid_at !== "string" || !Number.isFinite(Date.parse(tx.paid_at)) ||
      !signatureTimestamp ||
      tx?.currency !== order.currency_code
    ) {
      console.error("Paystack webhook did not match a successful verified order:", reference);
      return json({ error: "Payment could not be verified." }, 409);
    }

    if (order.status !== "paid") {
      const { data: updated, error: updateError } = await admin
        .from("store_orders")
        .update({
          status: "paid",
          paid_at: tx.paid_at,
          updated_at: new Date().toISOString(),
        })
        .eq("id", order.id)
        .neq("status", "paid")
        .select("id")
        .maybeSingle();

      if (updateError) {
        console.error("Webhook order update failed:", updateError.message);
        return json({ error: "Could not update the order." }, 500);
      }
      if (!updated) {
        const { data: latest } = await admin.from("store_orders")
          .select("status").eq("id", order.id).maybeSingle();
        if (latest?.status !== "paid") return json({ error: "Order status was not updated." }, 500);
      }
    }

    const { error: fulfilmentError } = await admin.from("store_order_fulfilments").upsert({
      order_id: order.id,
      user_id: order.user_id,
      fulfilment_type: order.store_products?.product_type === "digital" ? "digital" : "service",
      delivery_status: "not_started",
      delivery_summary: "Payment verified by Paystack. Awaiting manual fulfilment.",
      updated_at: new Date().toISOString(),
    }, { onConflict: "order_id", ignoreDuplicates: true });
    if (fulfilmentError) {
      console.error("Verified payment fulfilment queue write failed:", fulfilmentError.message);
      return json({ error: "Payment is verified, but delivery queue creation is pending webhook retry." }, 500);
    }

    const paidAt = tx.paid_at;
    const fractionDigits = new Intl.NumberFormat("en", {
      style: "currency",
      currency: order.currency_code,
    }).resolvedOptions().maximumFractionDigits;
    const majorAmount = Number(tx.amount) / (10 ** fractionDigits);
    if (!Number.isFinite(majorAmount) || majorAmount <= 0) {
      console.error("Verified payment has an unsupported amount representation:", reference);
      return json({ error: "Verified payment amount could not be reconciled." }, 409);
    }

    const transactionId = Number(tx.id);
    if (!Number.isSafeInteger(transactionId) || transactionId <= 0) {
      return json({ error: "Verified payment has no exact transaction ID." }, 409);
    }
    const payloadSha256 = await sha256Hex(rawBytes);
    const { error: ledgerError } = await admin.rpc("velora_record_verified_paystack_receipt", {
      p_store_order_id: order.id,
      p_payment_reference: reference,
      p_transaction_id: transactionId,
      p_amount_kobo: Number(order.amount_kobo),
      p_currency: order.currency_code,
      p_paid_at: paidAt,
      p_verification: "paystack_webhook_signature",
      p_evidence_url: paystackEvidenceUrl(tx),
      p_payload_sha256: payloadSha256,
      p_signature_timestamp: signatureTimestamp,
    });

    if (ledgerError) {
      console.error("Verified payment ledger write failed:", ledgerError.message);
      return json({ error: "Payment is verified, but revenue reconciliation is pending webhook retry." }, 500);
    }

    return json({ received: true, paid: true, reference });
  } catch (error) {
    console.error("Paystack webhook error:", error);
    return json({ error: "Webhook processing failed." }, 500);
  }
});
