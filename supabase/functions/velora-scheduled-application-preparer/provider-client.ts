export type ProviderUsage = Record<string, unknown>;
export type DraftResult = {
  output: string;
  provider: "groq" | "google_gemini";
  model: string;
  usage: ProviderUsage;
  latency_ms: number;
  attempts: number;
  fallback_used: boolean;
};
export type ProviderOptions = {
  groqKey?: string;
  groqModel: string;
  geminiKey?: string;
  geminiModel: string;
  allowGeminiFallback: boolean;
  maxOutputTokens: number;
  timeoutMs?: number;
  maxAttempts?: number;
  maxResponseBytes?: number;
  fetchImpl?: typeof fetch;
  sleep?: (ms: number) => Promise<void>;
};
const RETRYABLE = new Set([408, 425, 429, 500, 502, 503, 504]);
const bounded = (value: number, min: number, max: number, fallback: number) =>
  Number.isFinite(value) ? Math.max(min, Math.min(max, Math.floor(value))) : fallback;

class ProviderError extends Error {
  constructor(
    readonly code: string,
    readonly retryable = false,
    readonly attempts = 1,
  ) { super(code); }
}

async function readWithAbort(reader: ReadableStreamDefaultReader<Uint8Array>, signal: AbortSignal) {
  if (signal.aborted) throw new ProviderError("provider_timeout", true);
  let onAbort: (() => void) | undefined;
  try {
    return await Promise.race([
      reader.read(),
      new Promise<never>((_resolve, reject) => {
        onAbort = () => reject(new ProviderError("provider_timeout", true));
        signal.addEventListener("abort", onAbort, { once: true });
      }),
    ]);
  } finally {
    if (onAbort) signal.removeEventListener("abort", onAbort);
  }
}

async function readJsonBounded(response: Response, limit: number, signal: AbortSignal): Promise<any> {
  const declared = Number(response.headers.get("content-length"));
  if (Number.isFinite(declared) && declared > limit) {
    await response.body?.cancel("provider_response_too_large").catch(() => {});
    throw new ProviderError("provider_response_too_large");
  }
  if (!response.body) throw new ProviderError("provider_invalid_response");
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      if (signal.aborted) throw new ProviderError("provider_timeout", true);
      const { done, value } = await readWithAbort(reader, signal);
      if (done) break;
      total += value.byteLength;
      if (total > limit) {
        await reader.cancel("provider_response_too_large").catch(() => {});
        throw new ProviderError("provider_response_too_large");
      }
      chunks.push(value);
    }
  } catch (error) {
    if (error instanceof ProviderError) { if (signal.aborted) await reader.cancel().catch(() => {}); throw error; }
    if (signal.aborted) { await reader.cancel().catch(() => {}); throw new ProviderError("provider_timeout", true); }
    throw new ProviderError("provider_network_error", true);
  } finally {
    try { reader.releaseLock(); } catch (_) {}
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  try {
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch (_) {
    throw new ProviderError("provider_invalid_response");
  }
}

async function requestJson(
  url: string,
  init: RequestInit,
  options: Required<Pick<ProviderOptions, "timeoutMs" | "maxAttempts" | "maxResponseBytes">> &
    { fetchImpl: typeof fetch; sleep: (ms: number) => Promise<void> },
) {
  for (let attempt = 1; attempt <= options.maxAttempts; attempt++) {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), options.timeoutMs);
    let response: Response | undefined;
    try {
      response = await options.fetchImpl(url, {
        ...init, redirect: "error", signal: controller.signal,
      });
      if (!response.ok) {
        const retryable = RETRYABLE.has(response.status);
        const code = response.status === 401 || response.status === 403
          ? "provider_authentication_failed"
          : response.status === 429 ? "provider_rate_limited" : "provider_http_" + response.status;
        await response.body?.cancel().catch(() => {});
        if (!retryable) throw new ProviderError(code, false, attempt);
        if (attempt === options.maxAttempts) throw new ProviderError(code, true, attempt);
        const retryAfter = Number(response.headers.get("retry-after"));
        const delay = Number.isFinite(retryAfter) && retryAfter >= 0
          ? Math.min(2000, retryAfter * 1000) : Math.min(2000, 250 * 2 ** (attempt - 1));
        await options.sleep(delay);
        continue;
      }
      const payload = await readJsonBounded(response, options.maxResponseBytes, controller.signal);
      return { payload, attempts: attempt };
    } catch (error) {
      if (error instanceof ProviderError) {
        if (!error.retryable || attempt === options.maxAttempts) {
          throw new ProviderError(error.code, error.retryable, attempt);
        }
      } else if (controller.signal.aborted) {
        if (attempt === options.maxAttempts) throw new ProviderError("provider_timeout", true, attempt);
      } else {
        if (attempt === options.maxAttempts) throw new ProviderError("provider_network_error", true, attempt);
      }
      await options.sleep(Math.min(2000, 250 * 2 ** (attempt - 1)));
    } finally {
      clearTimeout(timeout);
    }
  }
  throw new ProviderError("provider_unavailable");
}

function groqOutput(payload: any) {
  const output = String(payload?.choices?.[0]?.message?.content || "").trim();
  if (!output) throw new ProviderError("provider_empty_response");
  return { output, usage: payload?.usage || {} };
}
function geminiOutput(payload: any) {
  const candidate = payload?.candidates?.[0];
  if (!candidate || (candidate.finishReason && candidate.finishReason !== "STOP")) {
    throw new ProviderError("provider_incomplete_response");
  }
  const output = (candidate.content?.parts || []).map((part: any) => part.text || "").join("").trim();
  if (!output) throw new ProviderError("provider_empty_response");
  return { output, usage: payload?.usageMetadata || {} };
}

export async function generateDraft(prompt: string, system: string, options: ProviderOptions): Promise<DraftResult> {
  const fetchImpl = options.fetchImpl || fetch;
  const sleep = options.sleep || ((ms: number) => new Promise((resolve) => setTimeout(resolve, ms)));
  const timeoutMs = bounded(options.timeoutMs ?? 45000, 1000, 60000, 45000);
  const maxAttempts = bounded(options.maxAttempts ?? 2, 1, 3, 2);
  const maxResponseBytes = bounded(options.maxResponseBytes ?? 1024 * 1024, 1024, 2 * 1024 * 1024, 1024 * 1024);
  const maxOutputTokens = bounded(options.maxOutputTokens, 256, 4200, 2800);
  const started = Date.now();
  let groqFailure: ProviderError | undefined;

  if (options.groqKey) {
    try {
      const { payload, attempts } = await requestJson(
        "https://api.groq.com/openai/v1/chat/completions",
        {
          method: "POST",
          headers: { Authorization: "Bearer " + options.groqKey, "Content-Type": "application/json" },
          body: JSON.stringify({
            model: options.groqModel,
            messages: [{ role: "system", content: system }, { role: "user", content: prompt }],
            max_completion_tokens: maxOutputTokens,
            temperature: 0.15,
          }),
        },
        { fetchImpl, sleep, timeoutMs, maxAttempts, maxResponseBytes },
      );
      const parsed = groqOutput(payload);
      return {
        ...parsed, provider: "groq", model: options.groqModel,
        latency_ms: Date.now() - started, attempts, fallback_used: false,
      };
    } catch (error) {
      groqFailure = error instanceof ProviderError
        ? error : new ProviderError("provider_network_error", true);
      // Never mask credential/configuration, malformed, oversized or incomplete responses with fallback.
      if (!groqFailure.retryable) throw groqFailure;
    }
  }

  if (!options.geminiKey || !options.allowGeminiFallback) {
    throw groqFailure || new ProviderError("provider_not_configured");
  }
  const { payload, attempts } = await requestJson(
    "https://generativelanguage.googleapis.com/v1beta/models/" +
      encodeURIComponent(options.geminiModel) + ":generateContent",
    {
      method: "POST",
      headers: { "x-goog-api-key": options.geminiKey, "Content-Type": "application/json" },
      body: JSON.stringify({
        systemInstruction: { parts: [{ text: system }] },
        contents: [{ role: "user", parts: [{ text: prompt }] }],
        generationConfig: { maxOutputTokens, temperature: 0.15 },
      }),
    },
    { fetchImpl, sleep, timeoutMs, maxAttempts, maxResponseBytes },
  );
  const parsed = geminiOutput(payload);
  return {
    ...parsed, provider: "google_gemini", model: options.geminiModel,
    latency_ms: Date.now() - started,
    attempts: (groqFailure?.attempts || 0) + attempts,
    fallback_used: true,
  };
}
