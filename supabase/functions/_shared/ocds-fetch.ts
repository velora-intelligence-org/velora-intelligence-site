export type FetchLike = (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
export type SleepLike = (milliseconds: number) => Promise<void>;

function retryDelay(response: Response, attempt: number, now = Date.now()): number {
  const header = response.headers.get("retry-after");
  if (header) {
    const seconds = Number(header);
    const parsed = Number.isFinite(seconds) ? seconds * 1000 : Date.parse(header) - now;
    if (Number.isFinite(parsed)) return Math.min(30_000, Math.max(0, parsed));
  }
  return Math.min(30_000, 1_000 * 2 ** attempt);
}

export async function fetchOcdsJson(
  url: string,
  fetchImpl: FetchLike = fetch,
  sleep: SleepLike = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
): Promise<Record<string, unknown>> {
  for (let attempt = 0; attempt < 3; attempt++) {
    const response = await fetchImpl(url, {
      method: "GET",
      headers: { Accept: "application/json" },
      signal: AbortSignal.timeout(30_000),
    });
    if ((response.status === 429 || response.status >= 500) && attempt < 2) {
      await sleep(retryDelay(response, attempt));
      continue;
    }
    const raw = await response.text();
    if (!response.ok) {
      throw new Error("South Africa eTenders API HTTP " + response.status + ": " + raw.slice(0, 500));
    }
    const payload: unknown = JSON.parse(raw);
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
      throw new Error("South Africa eTenders API returned a non-object JSON payload.");
    }
    return payload as Record<string, unknown>;
  }
  throw new Error("South Africa eTenders API retry budget exhausted.");
}
