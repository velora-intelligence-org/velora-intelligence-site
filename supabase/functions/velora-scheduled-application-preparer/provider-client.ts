export type ProviderUsage = { prompt_tokens?: number; completion_tokens?: number; total_tokens?: number; input_tokens?: number; output_tokens?: number };
export type DraftResult = { output: string; provider: "groq" | "google_gemini"; model: string; usage: ProviderUsage | Record<string, unknown>; latency_ms: number; attempts: number; fallback_used: boolean };
export type ProviderOptions = {
  groqKey?: string; groqModel: string; geminiKey?: string; geminiModel: string;
  allowGeminiFallback: boolean; maxOutputTokens: number; timeoutMs?: number;
  maxAttempts?: number; fetchImpl?: typeof fetch; sleep?: (ms: number) => Promise<void>;
};
const RETRYABLE = new Set([408, 425, 429, 500, 502, 503, 504]);
const bounded = (n: number, min: number, max: number, fallback: number) => Number.isFinite(n) ? Math.max(min, Math.min(max, Math.floor(n))) : fallback;
function retryAfterMs(response: Response | null, attempt: number): number {
  const header = response?.headers.get("retry-after");
  const seconds = header ? Number(header) : NaN;
  return Number.isFinite(seconds) && seconds >= 0
    ? Math.min(2000, seconds * 1000)
    : Math.min(2000, 250 * 2 ** (attempt - 1));
}
async function requestJson(url: string, init: RequestInit, options: Required<Pick<ProviderOptions,"timeoutMs"|"maxAttempts">> & { fetchImpl: typeof fetch; sleep: (ms:number)=>Promise<void> }) {
  let lastError = "provider_unavailable";
  for (let attempt = 1; attempt <= options.maxAttempts; attempt++) {
    let response: Response | null = null;
    try {
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort("provider_timeout"), options.timeoutMs);
      let payload: any;
      try {
        response = await options.fetchImpl(url, { ...init, redirect: "error", signal: controller.signal });
        try {
          payload = await response.json();
        } catch (bodyError) {
          if (controller.signal.aborted) throw new Error("provider_timeout");
          payload = {};
        }
      } finally { clearTimeout(timeout); }
      if (response.ok) return { payload, attempts: attempt };
      const status = response.status;
      lastError = status === 401 || status === 403 ? "provider_authentication_failed"
        : status === 429 ? "provider_rate_limited"
        : "provider_http_" + status;
      if (!RETRYABLE.has(status) || attempt === options.maxAttempts) {
        const error = new Error(lastError) as Error & { status?: number; attempts?: number }; error.status = status; error.attempts = attempt; throw error;
      }
    } catch (error) {
      const status = (error as Error & { status?: number }).status;
      if (status) throw error;
      lastError = (error as Error).name === "AbortError" || String((error as Error).message).includes("provider_timeout")
        ? "provider_timeout" : "provider_network_error";
      if (attempt === options.maxAttempts) { const finalError = new Error(lastError) as Error & { attempts?: number }; finalError.attempts = attempt; throw finalError; }
    }
    await options.sleep(retryAfterMs(response, attempt));
  }
  throw new Error(lastError);
}
function extractGroq(payload: any): { output: string; usage: ProviderUsage | Record<string, unknown> } {
  return { output: String(payload?.choices?.[0]?.message?.content || "").trim(), usage: payload?.usage || {} };
}
function extractGemini(payload: any): { output: string; usage: ProviderUsage | Record<string, unknown> } {
  const candidate = payload?.candidates?.[0];
  if (!candidate || (candidate.finishReason && candidate.finishReason !== "STOP")) throw new Error("provider_incomplete_response");
  return { output: (candidate.content?.parts || []).map((part: any) => part.text || "").join("").trim(), usage: payload?.usageMetadata || {} };
}
export async function generateDraft(prompt: string, system: string, options: ProviderOptions): Promise<DraftResult> {
  const fetchImpl = options.fetchImpl || fetch;
  const sleep = options.sleep || ((ms: number) => new Promise(resolve => setTimeout(resolve, ms)));
  const timeoutMs = bounded(options.timeoutMs ?? 45000, 1000, 60000, 45000);
  const maxAttempts = bounded(options.maxAttempts ?? 2, 1, 3, 2);
  const maxOutputTokens = bounded(options.maxOutputTokens, 256, 4200, 2800);
  const started = Date.now();
  let groqError = "groq_not_configured";
  let groqAttempts = 0;
  if (options.groqKey) {
    try {
      const { payload, attempts } = await requestJson("https://api.groq.com/openai/v1/chat/completions", {
        method: "POST", headers: { Authorization: "Bearer " + options.groqKey, "Content-Type": "application/json" },
        body: JSON.stringify({ model: options.groqModel, messages: [{ role: "system", content: system }, { role: "user", content: prompt }], max_completion_tokens: maxOutputTokens, temperature: 0.15 })
      }, { fetchImpl, sleep, timeoutMs, maxAttempts });
      const parsed = extractGroq(payload);
      if (!parsed.output) throw new Error("provider_empty_response");
      return { output: parsed.output, provider: "groq", model: options.groqModel, usage: parsed.usage, latency_ms: Date.now()-started, attempts, fallback_used: false };
    } catch (error) { groqError = String((error as Error).message || "provider_error").slice(0, 80); groqAttempts = Number((error as Error & { attempts?: number }).attempts) || 1; }
  }
  if (!options.geminiKey || !options.allowGeminiFallback) throw new Error(groqError);
  const { payload, attempts } = await requestJson("https://generativelanguage.googleapis.com/v1beta/models/" + encodeURIComponent(options.geminiModel) + ":generateContent", {
    method: "POST", headers: { "x-goog-api-key": options.geminiKey, "Content-Type": "application/json" },
    body: JSON.stringify({ systemInstruction: { parts: [{ text: system }] }, contents: [{ role: "user", parts: [{ text: prompt }] }], generationConfig: { maxOutputTokens, temperature: 0.15 } })
  }, { fetchImpl, sleep, timeoutMs, maxAttempts });
  const parsed = extractGemini(payload);
  if (!parsed.output) throw new Error("provider_empty_response");
  return { output: parsed.output, provider: "google_gemini", model: options.geminiModel, usage: parsed.usage, latency_ms: Date.now()-started, attempts: groqAttempts + attempts, fallback_used: true };
}
