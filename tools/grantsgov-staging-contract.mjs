import { verifyOneGrantsGovSourceRecord } from "../supabase/functions/_shared/grantsgov-readonly-api-adapter.ts";
import {
  parseGrantsGovOpenDate,
  parseGrantsGovCloseDate,
} from "../supabase/functions/_shared/grantsgov-status-verifier.ts";

// Explicit live staging contract; intentionally excluded from offline node:test globs.
const BASE = "https://api.staging.grants.gov";
const SEARCH = BASE + "/v1/api/search2";
const STATUSES = "posted|forecasted|closed|archived";
const MAX_BYTES = 1024 * 1024;
const TIMEOUT_MS = 10_000;

function isRecord(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
function normalizeTitle(value) {
  return String(value ?? "").normalize("NFKD").replace(/[\u0300-\u036f]/g, "")
    .toLowerCase().replace(/[^a-z0-9]+/g, " ").trim().replace(/\s+/g, " ");
}
async function post(body) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
  try {
    const response = await fetch(SEARCH, {
      method: "POST",
      headers: { "content-type": "application/json", "accept": "application/json", "user-agent": "VeloraOfficialGrantsGovStagingContract/1.0" },
      body: JSON.stringify(body),
      redirect: "error",
      signal: controller.signal,
    });
    if (!response.ok) throw new Error("Staging API returned HTTP " + response.status + ".");
    const length = Number(response.headers.get("content-length"));
    if (Number.isFinite(length) && length > MAX_BYTES) throw new Error("Staging response exceeded 1 MiB.");
    const bytes = new Uint8Array(await response.arrayBuffer());
    if (bytes.byteLength > MAX_BYTES) throw new Error("Staging response exceeded 1 MiB.");
    const payload = JSON.parse(new TextDecoder().decode(bytes));
    if (!isRecord(payload) || Number(payload.errorcode) !== 0 || !isRecord(payload.data)) {
      throw new Error("Staging API response envelope was malformed or reported an error.");
    }
    return payload;
  } finally {
    clearTimeout(timer);
  }
}

const discovery = await post({
  rows: "10",
  keyword: "health",
  oppStatuses: STATUSES,
  eligibilities: "",
  agencies: "",
  aln: "",
  fundingCategories: "",
});
const hits = Array.isArray(discovery.data.oppHits) ? discovery.data.oppHits : [];
const now = Date.now();
const usable = hits.filter(hit => {
  if (!isRecord(hit) || !/^\d+$/.test(String(hit.id ?? "")) ||
      !String(hit.number ?? "").trim() || !String(hit.title ?? "").trim()) return false;
  const status = String(hit.oppStatus ?? "").toLowerCase();
  if (!["posted", "forecasted", "closed", "archived"].includes(status)) return false;
  if (status === "posted") {
    if (hit.openDate && (parseGrantsGovOpenDate(hit.openDate) ?? Number.POSITIVE_INFINITY) > now) return false;
    if (hit.openDate && parseGrantsGovOpenDate(hit.openDate) === null) return false;
    if (hit.closeDate && (parseGrantsGovCloseDate(hit.closeDate) ?? Number.NEGATIVE_INFINITY) < now) return false;
    if (hit.closeDate && parseGrantsGovCloseDate(hit.closeDate) === null) return false;
  }
  return true;
});
usable.sort((a,b) => {
  const rank = { posted: 0, forecasted: 1, closed: 2, archived: 3 };
  return rank[String(a.oppStatus).toLowerCase()] - rank[String(b.oppStatus).toLowerCase()];
});
const candidate = usable[0];
if (!candidate) {
  throw new Error("Official staging Search2 returned no usable, current test record with numeric ID, opportunity number, title and recognized status.");
}

const negative = await post({
  rows: "10",
  keyword: String(candidate.title),
  oppNum: "VELORA-NONEXISTENT-20270101",
  eligibilities: "",
  agencies: "",
  oppStatuses: STATUSES,
  aln: "",
  fundingCategories: "",
});
const negativeHits = Array.isArray(negative.data.oppHits) ? negative.data.oppHits : [];
if (negativeHits.some(hit =>
  isRecord(hit) &&
  (String(hit.id ?? "") === String(candidate.id) ||
   String(hit.number ?? "") === String(candidate.number))
)) {
  throw new Error("Negative-number lookup returned the known staging record; exact-number filter behavior is not safe.");
}

const verified = await verifyOneGrantsGovSourceRecord(
  { id: String(candidate.id), title: String(candidate.title) },
  { baseUrl: BASE },
);
if (!verified.ok) {
  throw new Error("The shared adapter failed against the official staging record: " + verified.reason);
}
if (verified.result.verification === "unverified") {
  throw new Error("The shared adapter could not establish a conclusive staging status; adapter remains unapproved.");
}

const observedStatuses = [...new Set(hits.map(hit => String(hit?.oppStatus ?? "").toLowerCase()).filter(Boolean))].sort();
console.log(JSON.stringify({
  ok: true,
  environment: BASE,
  candidate: {
    id: String(candidate.id),
    opportunityNumber: String(candidate.number),
    title: String(candidate.title),
    publisherStatus: String(candidate.oppStatus),
  },
  negativeNumberLookup: "passed",
  sharedAdapterDecision: verified.result.verification,
  statusLabelsObserved: observedStatuses,
  statusLabelsNotObserved: ["posted", "forecasted", "closed", "archived"].filter(x => !observedStatuses.includes(x)),
  publisherRequests: 4,
  productionApiContacted: false,
  productionDatabaseChanged: false,
  note: "A passing staging contract validates the observed record and negative-number filter only. Status labels not observed remain unvalidated; this does not authorize production deployment or scheduling.",
}, null, 2));
