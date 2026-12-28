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
  const messageBuffer = new ArrayBuffer(message.byteLength);
  new Uint8Array(messageBuffer).set(message);
  const signature = new Uint8Array(await crypto.subtle.sign("HMAC", key, messageBuffer));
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

async function validLegacyPaystackSignature(rawBody: Uint8Array, header: string, secret: string): Promise<boolean> {
  if (!/^[0-9a-f]{128}$/i.test(header)) return false;
  const expected = await hmacSha512Hex(secret, rawBody);
  return safeEqualHex(expected, header);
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
    const legacySignature = req.headers.get("x-paystack-signature") || "";
    let signatureValid = false;

    if (signature) {
      if (!signingSecret) {
        console.error("Live Paystack webhook signing secret is missing.");
        return json({ error: "Webhook signing secret is not configured." }, 503);
      }
      signatureValid = await validPaystackSignature(rawBytes, signature, signingSecret);
    } else if (legacySignature) {
      // Backward-compatible verification for Paystack's deprecated X-Paystack-Signature.
      signatureValid = await validLegacyPaystackSignature(rawBytes, legacySignature, paystackKey);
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
      Number(tx?.amount) !== Number(order.amount_kobo) ||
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
          paid_at: tx.paid_at || new Date().toISOString(),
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

    const productRelation = Array.isArray(order.store_products)
      ? order.store_products[0]
      : order.store_products;
    const { error: fulfilmentError } = await admin.from("store_order_fulfilments").upsert({
      order_id: order.id,
      user_id: order.user_id,
      fulfilment_type: productRelation?.product_type === "digital" ? "digital" : "service",
      delivery_status: "not_started",
      delivery_summary: "Payment verified by Paystack. Awaiting manual fulfilment.",
      updated_at: new Date().toISOString(),
    }, { onConflict: "order_id", ignoreDuplicates: true });
    if (fulfilmentError) {
      console.error("Verified payment fulfilment queue write failed:", fulfilmentError.message);
      return json({ error: "Payment is verified, but delivery queue creation is pending webhook retry." }, 500);
    }

    const paidAt = tx.paid_at || new Date().toISOString();
    const fractionDigits = new Intl.NumberFormat("en", {
      style: "currency",
      currency: order.currency_code,
    }).resolvedOptions().maximumFractionDigits ?? 2;
    const majorAmount = Number(tx.amount) / (10 ** fractionDigits);
    if (!Number.isFinite(majorAmount) || majorAmount <= 0) {
      console.error("Verified payment has an unsupported amount representation:", reference);
      return json({ error: "Verified payment amount could not be reconciled." }, 409);
    }

    // A reported row for this exact order may be promoted only after this
    // request has independently verified the matching live Paystack transaction.
    // Never overwrite an already-verified receipt. A conditional UPDATE serializes
    // concurrent webhook/verifier delivery; the fallback insert handles first writes.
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
        paystack_domain: tx.domain ?? "unknown",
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
      return json({ error: "Payment is verified, but revenue reconciliation is pending webhook retry." }, 500);
    }

    if (!promotedReceipt) {
      const { error: insertError } = await admin.from("global_revenue_ledger").upsert(receiptPayload, {
        onConflict: "organization_id,store_order_id",
        ignoreDuplicates: true,
      });
      if (insertError) {
        console.error("Verified payment ledger write failed:", insertError.message);
        return json({ error: "Payment is verified, but revenue reconciliation is pending webhook retry." }, 500);
      }
    }

    // A duplicate conflict may be an already-verified row or a mismatched reported
    // row. Confirm the persisted record before acknowledging the payment event.
    const { data: reconciledReceipt, error: reconcileError } = await admin
      .from("global_revenue_ledger")
      .select("id,created_by,entry_type,status,amount,currency_code,payment_reference,store_order_id,evidence_notes")
      .eq("organization_id", receiptPayload.organization_id)
      .eq("store_order_id", order.id)
      .maybeSingle();

    if (reconcileError || !reconciledReceipt) {
      console.error("Verified payment ledger reconciliation lookup failed:", reconcileError?.message);
      return json({ error: "Payment is verified, but revenue reconciliation could not be confirmed." }, 500);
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
      return json({ error: "Payment is verified, but the revenue ledger contains a conflicting receipt. Reconciliation is required." }, 409);
    }

    return json({ received: true, paid: true, reference });
  } catch (error) {
    console.error("Paystack webhook error:", error);
    return json({ error: "Webhook processing failed." }, 500);
  }
});
