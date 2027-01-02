import { fetchPinnedHttpsPostJson } from "./pinned-https-transport.ts";
import {
  normalizeGrantsGovTitle,
  verifyGrantsGovPayloads,
  type GrantsGovStoredIdentity,
  type GrantsGovVerification,
} from "./grantsgov-status-verifier.ts";

const DEFAULT_BASE_URL = "https://api.grants.gov";
const ALLOWED_BASE_URLS = new Set(["https://api.grants.gov", "https://api.staging.grants.gov"]);
const OPPORTUNITY_STATUSES = "posted|forecasted|closed|archived";
const MAX_RESPONSE_BYTES = 1024 * 1024;
const REQUEST_TIMEOUT_MS = 10_000;
const MAX_EVIDENCE_AGE_MS = 5 * 60 * 1000;

export type GrantsGovSourceRecord = { id: string; title: string };

export type GrantsGovAdapterResult =
  | {
    ok: true;
    result: GrantsGovVerification;
    evidence: {
      detailCapturedAt: string;
      searchCapturedAt: string;
      detailEndpoint: string;
      searchEndpoint: string;
    };
  }
  | {
    ok: false;
    verification: "unverified";
    reason: string;
    checkedAt: string;
  };

type Fetcher = (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;

function failure(reason: string, now: () => Date): GrantsGovAdapterResult {
  return { ok: false, verification: "unverified", reason, checkedAt: now().toISOString() };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

async function boundedJson(
  fetcher: Fetcher,
  url: string,
  body: Record<string, unknown>,
  now: () => Date,
): Promise<{ payload: unknown; capturedAt: string } | { error: string }> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    const response = await fetcher(url, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "accept": "application/json",
        "user-agent": "VeloraReadOnlyGrantsVerifier/1.0",
      },
      body: JSON.stringify(body),
      redirect: "error",
      signal: controller.signal,
    });
    if (!response.ok) {
      try { await response.body?.cancel(); } catch { /* best effort */ }
      return { error: "Grants.gov returned HTTP " + response.status + "." };
    }
    const declaredLength = Number(response.headers.get("content-length"));
    if (Number.isFinite(declaredLength) && declaredLength > MAX_RESPONSE_BYTES) {
      try { await response.body?.cancel(); } catch { /* best effort */ }
      return { error: "Grants.gov response exceeded the 1 MiB limit." };
    }
    if (!response.body) return { error: "Grants.gov response body was empty." };
    const reader = response.body.getReader();
    const chunks: Uint8Array[] = [];
    let total = 0;
    try {
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        total += value.byteLength;
        if (total > MAX_RESPONSE_BYTES) {
          try { await reader.cancel(); } catch { /* best effort */ }
          return { error: "Grants.gov response exceeded the 1 MiB limit." };
        }
        chunks.push(value);
      }
    } finally {
      reader.releaseLock();
    }
    const bytes = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
    let payload: unknown;
    try { payload = JSON.parse(new TextDecoder().decode(bytes)); }
    catch { return { error: "Grants.gov returned malformed JSON." }; }
    return { payload, capturedAt: now().toISOString() };
  } catch (error) {
    return { error: error instanceof Error && error.name === "AbortError"
      ? "Grants.gov request timed out."
      : "Grants.gov request failed before a trustworthy response was received." };
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Read-only verification for the actual Velora row shape: the database stores
 * the numeric Grants.gov source record ID and title, while opportunityNumber
 * is retrieved from the official detail endpoint before Search2 is queried.
 */
export async function verifyOneGrantsGovSourceRecord(
  stored: GrantsGovSourceRecord,
  options: { fetcher?: Fetcher; now?: () => Date; baseUrl?: string } = {},
): Promise<GrantsGovAdapterResult> {
  const fetcher: Fetcher = options.fetcher ?? ((input, init = {}) => {
    if (init.method !== "POST" || typeof init.body !== "string") {
      return Promise.reject(new Error("Grants.gov adapter permits JSON POST requests only."));
    }
    return fetchPinnedHttpsPostJson(String(input), init.body, {}, init.signal ?? undefined);
  });
  const now = options.now ?? (() => new Date());
  const baseUrl = options.baseUrl ?? DEFAULT_BASE_URL;
  if (!ALLOWED_BASE_URLS.has(baseUrl)) return failure("Unsupported Grants.gov API environment.", now);
  const searchUrl = baseUrl + "/v1/api/search2";
  const detailUrl = baseUrl + "/v1/api/fetchOpportunity";
  const id = String(stored.id ?? "").trim();
  const title = String(stored.title ?? "").trim();
  if (!/^\d+$/.test(id) || !Number.isSafeInteger(Number(id)) || !title) {
    return failure("Stored Grants.gov numeric ID or title is invalid.", now);
  }

  const detail = await boundedJson(fetcher, detailUrl, { opportunityId: Number(id) }, now);
  if ("error" in detail) return failure(detail.error, now);
  if (!isRecord(detail.payload) || Number(detail.payload.errorcode) !== 0 || !isRecord(detail.payload.data)) {
    return failure("fetchOpportunity response envelope is malformed or reports an API error.", now);
  }
  const detailData = detail.payload.data;
  const detailId = String(detailData.id ?? "").trim();
  const opportunityNumber = String(detailData.opportunityNumber ?? "").trim();
  const detailTitle = String(detailData.opportunityTitle ?? "").trim();
  if (detailId !== id || !opportunityNumber || !detailTitle ||
      normalizeGrantsGovTitle(detailTitle) !== normalizeGrantsGovTitle(title)) {
    return failure("fetchOpportunity identity does not exactly match the stored source record.", now);
  }

  const search = await boundedJson(fetcher, searchUrl, {
    rows: "10",
    keyword: "",
    oppNum: opportunityNumber,
    eligibilities: "",
    agencies: "",
    oppStatuses: OPPORTUNITY_STATUSES,
    aln: "",
    fundingCategories: "",
  }, now);
  if ("error" in search) return failure(search.error, now);

  const checkedAt = now().toISOString();
  const evidenceCapturedAt = new Date(Math.min(
    Date.parse(detail.capturedAt),
    Date.parse(search.capturedAt),
  )).toISOString();
  const identity: GrantsGovStoredIdentity = { id, opportunityNumber, title };
  const result = verifyGrantsGovPayloads({
    stored: identity,
    detailPayload: detail.payload,
    searchPayload: search.payload,
    checkedAt,
    evidenceCapturedAt,
    maxEvidenceAgeMs: MAX_EVIDENCE_AGE_MS,
  });
  return {
    ok: true,
    result,
    evidence: {
      detailCapturedAt: detail.capturedAt,
      searchCapturedAt: search.capturedAt,
      detailEndpoint: detailUrl,
      searchEndpoint: searchUrl,
    },
  };
}
