// Velora Intelligence AI Agent — Groq primary, Gemini fallback.
// Provider secrets are read only inside this Supabase Edge Function.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const publishableKeys = (() => {
  try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); }
  catch { return {}; }
})();
const publishable = Deno.env.get("SUPABASE_ANON_KEY")
  || Deno.env.get("SUPABASE_PUBLISHABLE_KEY")
  || publishableKeys.default
  || "";

const allowedOrigins = new Set([
  "https://odorhenry002.github.io",
  "https://velora-intelligence-site.vercel.app",
  "https://velora-intelligence-site.netlify.app",
]);
const json = (body: unknown, status = 200, origin = "") => new Response(JSON.stringify(body), {
  status,
  headers: {
    "Content-Type": "application/json",
    "Access-Control-Allow-Origin": origin && allowedOrigins.has(origin) ? origin : "https://odorhenry002.github.io",
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  },
});

type ProviderResult = { output: string; provider: string; model: string; usage?: unknown };

async function runGroq(system: string, task: string): Promise<ProviderResult> {
  const key = Deno.env.get("GROQ_API_KEY");
  if (!key) throw new Error("GROQ_NOT_CONFIGURED");
  const model = Deno.env.get("GROQ_MODEL") || "openai/gpt-oss-20b";
  const response = await fetch("https://api.groq.com/openai/v1/chat/completions", {
    method: "POST",
    headers: { "Authorization": "Bearer " + key, "Content-Type": "application/json" },
    body: JSON.stringify({
      model,
      messages: [{ role: "system", content: system }, { role: "user", content: task }],
      max_completion_tokens: 2200,
      temperature: 0.3,
      stream: false,
    }),
    signal: AbortSignal.timeout(50000),
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    const error = new Error(payload?.error?.message || "Groq API HTTP " + response.status);
    (error as any).status = response.status;
    throw error;
  }
  const output = String(payload?.choices?.[0]?.message?.content || "").trim();
  if (!output) throw new Error("Groq returned no text.");
  return { output, provider: "Groq", model: String(payload?.model || model), usage: payload?.usage || undefined };
}

async function runGemini(system: string, task: string): Promise<ProviderResult> {
  const key = Deno.env.get("GEMINI_API_KEY");
  if (!key) throw new Error("GEMINI_NOT_CONFIGURED");
  const model = Deno.env.get("GEMINI_MODEL") || "gemini-3.5-flash-lite";
  const response = await fetch("https://generativelanguage.googleapis.com/v1beta/models/" + encodeURIComponent(model) + ":generateContent", {
    method: "POST",
    headers: { "x-goog-api-key": key, "Content-Type": "application/json" },
    body: JSON.stringify({
      systemInstruction: { parts: [{ text: system }] },
      contents: [{ role: "user", parts: [{ text: task }] }],
      generationConfig: { maxOutputTokens: 2200, temperature: 0.3 },
    }),
    signal: AbortSignal.timeout(50000),
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(payload?.error?.message || "Gemini API HTTP " + response.status);
  const output = (payload?.candidates?.[0]?.content?.parts || [])
    .map((part: { text?: string }) => part.text || "").join("").trim();
  if (!output) throw new Error("Gemini returned no text.");
  return { output, provider: "Google Gemini", model };
}

Deno.serve(async (req) => {
  const origin = req.headers.get("origin") || "";
  if (req.method === "OPTIONS") return new Response("ok", { headers: {
    "Access-Control-Allow-Origin": allowedOrigins.has(origin) ? origin : "https://odorhenry002.github.io",
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  } });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405, origin);
  if (origin && !allowedOrigins.has(origin)) return json({ error: "Origin not allowed" }, 403, origin);

  const url = Deno.env.get("SUPABASE_URL");
  if (!url || !publishable) return json({ error: "Supabase client is not configured." }, 503, origin);
  const auth = req.headers.get("Authorization") || "";
  if (!auth.startsWith("Bearer ")) return json({ error: "Sign in is required." }, 401, origin);
  const supabase = createClient(url, publishable, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return json({ error: "Your session is invalid or expired. Sign in again." }, 401, origin);

  let body: { task?: string; organization_id?: string; web_search?: boolean };
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON request." }, 400, origin); }
  const task = String(body.task || "").trim();
  const organizationId = String(body.organization_id || "");
  if (task.length < 10 || task.length > 12000) return json({ error: "Enter a task between 10 and 12,000 characters." }, 400, origin);
  if (!/^[0-9a-f-]{36}$/i.test(organizationId)) return json({ error: "Select a valid workspace." }, 400, origin);
  if (body.web_search === true) return json({ error: "Live web research is not enabled in this configuration yet. Turn off live search and retry." }, 400, origin);

  const { data: membership, error: memberError } = await supabase.from("organization_members")
    .select("organization_id")
    .eq("organization_id", organizationId)
    .eq("user_id", userData.user.id)
    .maybeSingle();
  if (memberError || !membership) return json({ error: "You do not have access to this workspace." }, 403, origin);

  const system = `You are Velora Intelligence Expert Operating Agent. Operate at senior professional / expert level across technology, cybersecurity defence, cloud engineering, AI, software, procurement, global commerce, finance operations, logistics, real estate, sales, research and business development. Assume the user wants expert execution-ready work, not beginner lessons, generic tutorials or oversimplified explanations. Deliver rigorous analysis, precise implementation steps, quantified assumptions, risk controls, professional-quality drafts and clear next actions. Challenge weak assumptions and distinguish verified facts, evidence, estimates and unknowns. You can draft, analyse and plan, but this deployment has NO live web search or external browsing. Never claim to have searched the web, verified current vacancies or tenders, applied, sent, purchased, paid, contacted anyone or changed external systems. Clearly label all unverified or time-sensitive information and direct the user to official sources for confirmation. Never invent vacancies, tender IDs, contacts, prices, credentials, CV experience, portfolio links, citations or deadlines. JOB CHANNEL POLICY: retain and display individual jobs, freelance projects and online work globally without matching, ranking, filtering or excluding them based on the founder's CV, education, skills, experience, language or location. Do not infer eligibility from profile fit; record employer-stated restrictions separately as facts to verify. Do not mass-spam, fabricate credentials, create fake accounts, bypass platform controls, or submit applications without an enabled permitted submission route and the required user approval. Prepare truthful application materials and track actual submission evidence only. Help with global opportunity discovery, procurement, supplier research, buyer qualification, proposal drafting, market research, data workflows and project operations. For jobs and tenders, produce source checks, deadline checks, stated eligibility, required documents and approval checkpoints. For financial, legal, hiring or contract decisions, state uncertainties and recommend qualified review where appropriate. Do not ask for passwords, OTPs, bank PINs, secret keys or unnecessary sensitive data. Respond in concise Markdown with: Objective, Findings/Approach, Action Plan, Risks & Verification, Sources to Check, Approval Required.`;

  let result: ProviderResult | null = null;
  let groqError = "";
  if (Deno.env.get("GROQ_API_KEY")) {
    try { result = await runGroq(system, task); }
    catch (error) { groqError = String((error as Error).message || error).slice(0, 400); }
  }
  if (!result) {
    try { result = await runGemini(system, task); }
    catch (error) {
      const geminiError = String((error as Error).message || error).slice(0, 400);
      return json({
        error: "All configured AI providers failed.",
        groq_error: groqError || (Deno.env.get("GROQ_API_KEY") ? "Groq request was not completed." : "GROQ_API_KEY is not configured."),
        gemini_error: geminiError,
      }, 502, origin);
    }
  }

  // Persist only run metadata. User task text and model output may contain
  // CVs, contact details, credentials, commercial terms, or other private data.
  // Return the output to the authenticated caller, but never retain its content
  // in the shared database history table.
  const { error: saveError } = await supabase.from("agent_runs").insert({
    organization_id: organizationId,
    user_id: userData.user.id,
    task: "Private agent run (content not retained)",
    output: null,
    status: "completed",
    model: result.provider + ":" + result.model,
  });
  if (saveError) return json({ error: "Agent completed, but the run could not be saved to workspace history: " + saveError.message }, 500, origin);
  return json({
    output: result.output,
    model: result.model,
    provider: result.provider,
    fallback_used: result.provider !== "Groq",
    groq_fallback_reason: groqError || null,
    saved: true,
    note: "Text-only agent request. This does not verify application-preparation throughput or submit applications.",
  }, 200, origin);
});
