import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/velora-cors.ts";

function reply(body: unknown, status = 200, origin = "") {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders(origin), "Content-Type": "application/json" },
  });
}

async function sha256(text: string) {
  const bytes = new TextEncoder().encode(text);
  return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") || "";
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders(origin) });
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405, origin);

  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const auth = req.headers.get("Authorization") || "";
  if (!url || !key) return reply({ error: "Service configuration unavailable" }, 503, origin);
  if (!auth.startsWith("Bearer ")) return reply({ error: "Sign in required" }, 401, origin);

  const db = createClient(url, key, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await db.auth.getUser();
  if (userError || !userData.user) return reply({ error: "Session invalid; sign in again" }, 401, origin);

  let body: { handoff_id?: string; idempotency_key?: string; questions?: unknown };
  try {
    body = await req.json();
  } catch {
    return reply({ error: "Invalid JSON" }, 400, origin);
  }

  const handoffId = String(body.handoff_id || "");
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(handoffId)) {
    return reply({ error: "Valid handoff ID required" }, 400, origin);
  }
  if (!Array.isArray(body.questions) || body.questions.length < 1 || body.questions.length > 15) {
    return reply({ error: "Capture between 1 and 15 questions per save" }, 400, origin);
  }

  const idempotencyKey = String(body.idempotency_key || "").trim() || crypto.randomUUID();
  if (idempotencyKey.length > 128) return reply({ error: "Idempotency key is too long" }, 400, origin);

  const allowedTypes = new Set(["text", "textarea", "email", "tel", "number", "date", "select", "radio", "checkbox", "file", "url", "unknown"]);
  const questions: unknown[] = [];
  for (const item of body.questions) {
    if (!item || typeof item !== "object") return reply({ error: "Invalid question item" }, 400, origin);
    const q = item as Record<string, unknown>;
    const prompt = String(q.prompt || "").trim();
    const fieldType = String(q.field_type || "unknown");
    if (!prompt || prompt.length > 2000 || !allowedTypes.has(fieldType)) {
      return reply({ error: "Each question needs a prompt (max 2,000 chars) and supported field type" }, 400, origin);
    }
    questions.push({
      field_key: q.field_key ? String(q.field_key).slice(0, 200) : null,
      prompt,
      field_type: fieldType,
      is_required: q.is_required === true,
      options: Array.isArray(q.options)
        ? q.options.slice(0, 30).map((option) => String(option).slice(0, 200))
        : [],
    });
  }

  const payloadHash = await sha256(JSON.stringify({ handoff_id: handoffId, questions }));
  const { data, error } = await db.rpc("velora_capture_portal_questions", {
    p_handoff_id: handoffId,
    p_idempotency_key: idempotencyKey,
    p_payload_hash: payloadHash,
    p_questions: questions,
  });
  if (error) return reply({ error: error.message }, 400, origin);
  return reply({ ...data, message: data?.idempotent
    ? "The same question batch was already saved."
    : "Questions captured. Answers remain unconfirmed until reviewed." }, 200, origin);
});
