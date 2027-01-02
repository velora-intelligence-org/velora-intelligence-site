import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";
import { classifySectorOpportunityCurrentStatus, SECTOR_CURRENT_STATUS_METHOD, shouldRefreshSectorOpportunityStatus } from "../_shared/sector-current-status-evidence.ts";

function toIsoTimestamp(value: unknown): string {
  const parsed = typeof value === "string" ? Date.parse(value) : Number.NaN;
  return Number.isFinite(parsed) ? new Date(parsed).toISOString() : "";
}

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const MAX_BYTES = 262144;
const TIMEOUT_MS = 12000;
const VERIFICATION_DEFINITION =
  "source_verified means an approved publisher/source URL returned HTTP 200/206 and the page content matched the stored title. It does not prove the listing is currently open, the deadline is valid, applicant eligibility, counterparty identity, or commercial legitimacy.";

const AGGREGATE_FEED_URLS = [
  "https://kadppa-backend-972168318932.us-central1.run.app/api/v1/exports/oc4ids",
  "https://procurement.tarabastate.gov.ng/api/ocds/packages/2026",
  "https://projects.worldbank.org/en/projects-operations/opportunities",
  "https://www.worldbank.org/en/projects-operations/procurement"
] as const;

const SOURCE_DOMAINS: Record<string, string[]> = {
  "canadabuys": ["canadabuys.canada.ca"],
  "world bank": ["projects.worldbank.org"],
  "kaduna state kadppa": ["kadppa-backend-972168318932.us-central1.run.app"],
  "grants.gov": ["grants.gov"],
  "ted europe": ["ted.europa.eu"],
  "jobicy": ["jobicy.com"],
  "himalayas": ["himalayas.app"],
  "remote ok": ["remoteok.com"],
  "we work remotely": ["weworkremotely.com"],
  "arbeitnow": ["arbeitnow.com", "arbeitnow.ch", "arbeitnow.fr", "arbeitnow.co.uk", "arbeitnow.nl"],
  "hacker news": ["news.ycombinator.com"],
  "ustda": ["ustda.gov"],
  "wordpress jobs": ["jobs.wordpress.net"],
  "taraba state": ["procurement.tarabastate.gov.ng"]
};

function approvedDomains(sourceName: string): string[] {
  const name = sourceName.toLowerCase();
  if (name.includes("freetender") || name.includes("public procurement ng")) return [];
  for (const [key, domains] of Object.entries(SOURCE_DOMAINS)) {
    if (name.includes(key)) return domains;
  }
  return [];
}

function isAllowedHost(host: string, domains: string[]): boolean {
  const normalized = host.toLowerCase().replace(/\.$/, "");
  return domains.some(domain => normalized === domain || normalized.endsWith("." + domain));
}

function normalizeText(value: string): string {
  return value.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
    .replace(/[^a-z0-9]+/g, " ").replace(/\s+/g, " ").trim();
}

async function readBounded(response: Response): Promise<string> {
  const reader = response.body?.getReader();
  if (!reader) return "";
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (total < MAX_BYTES) {
      const part = await reader.read();
      if (part.done) break;
      const chunk = part.value.subarray(0, MAX_BYTES - total);
      chunks.push(chunk);
      total += chunk.length;
      if (chunk.length < part.value.length) break;
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  return new TextDecoder("utf-8", { fatal: false }).decode(bytes);
}

function pageText(raw: string, contentType: string): string {
  if (contentType.includes("text/html") || contentType.includes("application/xhtml+xml")) {
    const title = raw.match(/<title[^>]*>([\s\S]*?)<\/title>/i)?.[1] || "";
    const metaTitles = [...raw.matchAll(/<meta\b[^>]*>/gi)].map((m) => m[0])
      .filter((tag) => /(?:property|name)=["'](?:og:title|twitter:title|title)["']/i.test(tag))
      .map((tag) => tag.match(/\bcontent=["']([^"']+)["']/i)?.[1] || "");
    const body = raw.replace(/<script[\s\S]*?<\/script>/gi, " ")
      .replace(/<style[\s\S]*?<\/style>/gi, " ")
      .replace(/<[^>]+>/g, " ")
      .replace(/&nbsp;|&#160;/gi, " ")
      .replace(/&amp;/gi, "&").replace(/&quot;/gi, '"')
      .replace(/&#39;|&apos;/gi, "'").replace(/\s+/g, " ").trim();
    return [title, ...metaTitles, body].join(" ");
  }
  return raw.replace(/\s+/g, " ").trim();
}

export async function inspect(row: any, fetcher: typeof fetch = fetch): Promise<Record<string, unknown>> {
  const checkedAt = new Date().toISOString();
  const url = (() => {
    try { return new URL(String(row.source_url || "")); } catch { return null; }
  })();
  let outcome = "not_checked_unapproved_source_domain";
  let httpStatus: number | null = null;
  let contentType = "";
  let titleMatch = false;
  let detail = "";
  let host = url?.hostname.toLowerCase() || null;
  let verified = false;
  let sourceRegistryId = "";
  let sourceRunId: string | null = null;
  let sourceRunKey: string | null = null;
  let closureSignals: string[] = [];
  let pageEvidenceText = "";

  const domains = approvedDomains(String(row.source_name || ""));
  if (!url || url.protocol !== "https:" || url.username || url.password) {
    outcome = "unsafe_or_invalid_url";
    detail = "Only credential-free HTTPS source URLs are eligible for automatic checks.";
  } else if (!domains.length) {
    outcome = "secondary_aggregator_or_unregistered_source";
    detail = "This source is not in the approved original-publisher domain allowlist; no automatic verification was attempted.";
  } else if (!isAllowedHost(url.hostname, domains)) {
    outcome = "source_domain_not_approved";
    detail = "The URL host does not match the approved domain for this registered source; no network request was made.";
  } else {
    try {
      // The registry URL is the publisher's registered feed/API endpoint; each
      // opportunity URL is a notice-specific page and must separately match the
      // approved publisher domain above.
      const { data: registryIdentity, error: registryIdentityError } = await row.db
        .from("sector_source_registry").select("source_url,permitted_fields")
        .eq("organization_id", ORG_ID)
        .eq("source_name", String(row.source_name || ""))
        .eq("enabled", true)
        .maybeSingle();
      if (registryIdentityError || !registryIdentity?.source_url) {
        throw new Error("Exact source registry identity was not found.");
      }
      const registryFields = Array.isArray(registryIdentity.permitted_fields)
        ? registryIdentity.permitted_fields as string[]
        : [];
      const verificationField = ["title", "notice_title", "notice-title", "tender"]
        .find((field) => registryFields.includes(field));
      if (!verificationField) {
        throw new Error("Source registry does not permit a title-equivalent verification field.");
      }
      sourceRegistryId = await assertScheduledSourceAllowed(
        row.db, ORG_ID, String(row.source_name || ""), String(registryIdentity.source_url),
        [verificationField]
      );
      sourceRunKey = crypto.randomUUID();
      const { data: sourceRun, error: sourceRunError } = await row.db.from("sector_source_runs").insert({
        organization_id: ORG_ID, source_registry_id: sourceRegistryId,
        source_name: String(row.source_name || ""), importer_key: "sector_opportunity_source_verifier",
        trigger_type: "scheduled", status: "running", idempotency_key: sourceRunKey,
        lease_token: sourceRunKey, heartbeat_at: checkedAt,
        attempt_number: 1, started_at: checkedAt, created_by: null,
        result_summary: { opportunity_id: row.id, source_url: String(row.source_url || ""), request_type: "source_page_verification" }
      }).select("id").single();
      if (sourceRunError) throw sourceRunError;
      sourceRunId = sourceRun.id;
    } catch (error) {
      return {
        id: row.id, title: row.title, source_name: row.source_name,
        outcome: "source_rights_preflight_denied", source_verified: false,
        detail: error instanceof Error ? error.message.slice(0, 400) : "Source rights preflight denied."
      };
    }
    try {
      const response = await fetcher(url.toString(), {
        method: "GET",
        redirect: "manual",
        headers: {
          "User-Agent": "VeloraSourceEvidenceBot/1.0 (+https://odorhenry002.github.io/velora-intelligence-site/)",
          "Accept": "text/html,application/xhtml+xml,application/json,text/plain;q=0.9,*/*;q=0.1",
        },
        signal: AbortSignal.timeout(TIMEOUT_MS)
      });
      httpStatus = response.status;
      contentType = response.headers.get("content-type") || "";
      if (httpStatus === 404 || httpStatus === 410) {
        outcome = "source_unavailable";
        detail = "The approved publisher URL returned 404/410. This does not prove that the opportunity is closed.";
        await response.body?.cancel().catch(() => {});
      } else if (httpStatus >= 300 && httpStatus < 400) {
        outcome = "redirect_requires_review";
        detail = "Redirects are not followed automatically; inspect the destination before changing verification state.";
        await response.body?.cancel().catch(() => {});
      } else if ((httpStatus === 200 || httpStatus === 206) &&
        (contentType.includes("text/html") || contentType.includes("application/xhtml+xml") ||
         contentType.includes("application/json") || contentType.startsWith("text/"))) {
        const raw = await readBounded(response);
        const text = pageText(raw, contentType);
        const storedTitle = String(row.title || "").trim();
        const lowerText = text.toLocaleLowerCase();
        const lowerTitle = storedTitle.toLocaleLowerCase();
        const normalizedTitle = normalizeText(storedTitle);
        const normalizedPage = normalizeText(text);
        pageEvidenceText = normalizedPage;
        titleMatch = storedTitle.length >= 8 &&
          (lowerText.includes(lowerTitle) ||
           (normalizedTitle.length >= 12 && normalizedPage.includes(normalizedTitle)));
        closureSignals = [
          "no longer accepting applications", "position has been filled",
          "this position has been filled", "job is no longer available",
          "applications are closed", "tender has been cancelled",
          "procurement has been cancelled", "vacancy is closed"
        ].filter(signal => normalizedPage.includes(normalizeText(signal)));
        if (titleMatch) {
          outcome = "reachable_title_match";
          detail = "Approved publisher URL is reachable and its bounded page content contains the stored title.";
          verified = true;
        } else {
          outcome = "reachable_title_mismatch";
          detail = "Approved publisher URL is reachable, but the bounded page content did not match the stored title.";
        }
      } else {
        outcome = "http_or_content_type_inconclusive";
        detail = "The publisher response was not a supported successful HTML/JSON/text response.";
        await response.body?.cancel().catch(() => {});
      }
    } catch (error) {
      outcome = "network_check_failed";
      detail = error instanceof Error ? error.message.slice(0, 400) : "Network check failed.";
    }
  }

  const prior = row.match_explanation && typeof row.match_explanation === "object" &&
    !Array.isArray(row.match_explanation) ? row.match_explanation : {};
  // Source-specific adapters (for example CanadaBuys) own source_verification.
  // Generic page checks use a separate namespace and must never erase that evidence.
  const priorSourceVerification = prior.source_page_verification && typeof prior.source_page_verification === "object"
    ? prior.source_page_verification
    : prior.source_verification && typeof prior.source_verification === "object"
    ? prior.source_verification : {};
  const priorCurrentStatusMethod = String(priorSourceVerification.current_status_method || "");
  const priorGenericStatusCheckedAt = toIsoTimestamp(priorSourceVerification.current_status_checked_at);
  const rowCurrentStatusCheckedAt = toIsoTimestamp(row.current_status_checked_at);
  const genericStatusStillOwns = priorCurrentStatusMethod === SECTOR_CURRENT_STATUS_METHOD &&
    !!priorGenericStatusCheckedAt && !!rowCurrentStatusCheckedAt &&
    priorGenericStatusCheckedAt === rowCurrentStatusCheckedAt;
  const canUpdateCurrentStatus = row.current_status_verification === "unverified" ||
    row.current_status_verification == null || genericStatusStillOwns;
  const statusDecision = classifySectorOpportunityCurrentStatus({
    titleMatch,
    pageText: pageEvidenceText,
    deadlineAt: row.deadline_at,
    publishedAt: row.published_at,
    nowMs: Date.parse(checkedAt)
  });
  const currentStatusMethod = canUpdateCurrentStatus && titleMatch
    ? SECTOR_CURRENT_STATUS_METHOD
    : genericStatusStillOwns ? SECTOR_CURRENT_STATUS_METHOD : null;
  const verification = {
    checked_at: checkedAt,
    method: "approved_source_domain_http_title_match",
    source_registry_id: sourceRegistryId,
    outcome,
    source_host: host,
    http_status: httpStatus,
    content_type: contentType || null,
    title_match: titleMatch,
    closure_signals: closureSignals,
    current_status_method: currentStatusMethod,
    current_status_checked_at: canUpdateCurrentStatus && titleMatch ? checkedAt : genericStatusStillOwns ? priorGenericStatusCheckedAt : null,
    current_status_evidence: {
      outcome: canUpdateCurrentStatus && titleMatch ? statusDecision.verification : "not_assessed",
      classification: statusDecision.verification,
      title_match: titleMatch,
      method: currentStatusMethod,
      open_signals: statusDecision.openSignals,
      closure_signals: statusDecision.closureSignals,
      has_future_deadline: statusDecision.hasFutureDeadline,
      has_recent_publication: statusDecision.hasRecentPublication,
      reason: statusDecision.reason
    },
    detail,
    definition: VERIFICATION_DEFINITION
  };
  const opportunityPatch: Record<string, unknown> = {
    source_verified: verified,
    match_explanation: { ...prior, source_page_verification: verification },
    updated_at: checkedAt
  };
  // Generic page text is diagnostic only; only source-specific record-level adapters
  // may produce verified_open or verified_not_open. Existing source-specific API
  // decisions are preserved; legacy generic-method claims are rechecked as unverified.
  if (canUpdateCurrentStatus && titleMatch) {
    // The checked-at timestamp is also a retry backoff for inconclusive records;
    // the preparation gate still requires the explicit verified_open status.
    opportunityPatch.current_status_verification = statusDecision.verification;
    opportunityPatch.current_status_checked_at = checkedAt;
  }
  if (sourceRunId && sourceRunKey) {
    const { data: heartbeatOk, error: heartbeatError } = await row.db.rpc("velora_heartbeat_source_run", {
      p_run_id: sourceRunId, p_lease_token: sourceRunKey
    });
    if (heartbeatError || heartbeatOk !== true) {
      return { id: row.id, title: row.title, source_name: row.source_name,
        outcome: "source_run_lease_lost", source_verified: false,
        detail: "The verifier lost ownership of its source-run record; no opportunity update was attempted." };
    }
  }
  let updateQuery = row.db.from("sector_opportunities").update(opportunityPatch)
    .eq("id", row.id).eq("organization_id", ORG_ID)
    .eq("source_verified", Boolean(row.source_verified));
  // Compare-and-set both current-status fields as well as source_verified. A
  // concurrent Grants.gov/CanadaBuys verifier must win rather than be overwritten.
  updateQuery = row.current_status_verification == null
    ? updateQuery.is("current_status_verification", null)
    : updateQuery.eq("current_status_verification", row.current_status_verification);
  updateQuery = row.current_status_checked_at == null
    ? updateQuery.is("current_status_checked_at", null)
    : updateQuery.eq("current_status_checked_at", row.current_status_checked_at);
  const { data: updatedOpportunity, error } = await updateQuery.select("id").maybeSingle();
  // A compare-and-set that matches no row means another process changed the
  // verification state. Treat it as a skipped stale write, not a successful check.
  let runUpdateError: unknown = null;
  if (sourceRunId && sourceRunKey) {
    const runStatus = error || httpStatus === null ? "failed" : !updatedOpportunity ? "partial" : (httpStatus === 200 || httpStatus === 206) ? "succeeded" : "partial";
    const { data: finalized, error: runError } = await row.db.rpc("velora_finalize_source_run", {
      p_run_id: sourceRunId, p_lease_token: sourceRunKey, p_status: runStatus,
      p_fetched_count: 1, p_candidate_count: 1, p_inserted_count: 0, p_duplicate_count: 0,
      p_rejected_count: 0, p_error_count: error || httpStatus === null ? 1 : 0,
      p_error_summary: error?.message || (httpStatus === null ? detail.slice(0, 1000) : null),
      p_next_retry_at: null,
      p_result_summary: { opportunity_id: row.id, source_url: String(row.source_url || ""), outcome, http_status: httpStatus, title_match: titleMatch, closure_signals: closureSignals, current_status_classification: statusDecision.verification, current_status_updated: canUpdateCurrentStatus && titleMatch }
    });
    runUpdateError = runError || (finalized !== true ? new Error("Source verifier lost lease ownership before finalization.") : null);
  }

  return {
    id: row.id,
    title: row.title,
    source_name: row.source_name,
    outcome: error ? "database_update_failed" : !updatedOpportunity ? "concurrent_verification_changed" : runUpdateError ? "source_run_persistence_failed" : outcome,
    http_status: httpStatus,
    title_match: titleMatch,
    source_verified: !error && Boolean(updatedOpportunity) && verified,
    current_status_classification: statusDecision.verification,
    current_status_verification: canUpdateCurrentStatus && titleMatch ? statusDecision.verification : row.current_status_verification,
    current_status_updated: !error && Boolean(updatedOpportunity) && canUpdateCurrentStatus && titleMatch,
    detail: error?.message || (!updatedOpportunity ? "Another process changed this record's source verification state; this stale result was not applied." : runUpdateError instanceof Error ? runUpdateError.message : detail)
  };
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });
    const db = ctx.supabaseAdmin;
    let body: { limit?: number } = {};
    try { body = await req.json(); } catch { /* empty scheduler payload is valid */ }
    const limit = Math.max(1, Math.min(10, Number.isFinite(Number(body.limit)) ? Math.floor(Number(body.limit)) : 10));

    const now = Date.now();
    const pending: any[] = [];
    const selectedSourceCounts = new Map<string, number>();
    const perSourceRunLimit = 2;
    let offset = 0;
    const pageSize = 250;
    while (pending.length < limit) {
      const { data: page, error: queryError } = await db.from("sector_opportunities")
        .select("id,title,source_url,source_name,source_verified,match_explanation,deadline_at,published_at,status,current_status_verification,current_status_checked_at")
        .eq("organization_id", ORG_ID)
        .in("source_verified", [false, true])
        .in("status", ["new","screening","qualified","pursuing","proposal_draft","awaiting_human_action"])
        .not("source_url", "is", null)
        .not("source_url", "in", `(${AGGREGATE_FEED_URLS.map(url => JSON.stringify(url)).join(",")})`)
        .order("deadline_at", { ascending: true, nullsFirst: false })
        .order("created_at", { ascending: true })
        .range(offset, offset + pageSize - 1);
      if (queryError) return Response.json({ error: queryError.message }, { status: 500 });
      if (!page?.length) break;
      for (const row of page) {
        const sourceVerification = row.match_explanation?.source_page_verification ??
          row.match_explanation?.source_verification;
        const checkedAt = sourceVerification?.checked_at;
        const parsed = checkedAt ? Date.parse(String(checkedAt)) : Number.NaN;
        const shouldRefresh = shouldRefreshSectorOpportunityStatus({
          sourceCheckedAt: Number.isFinite(parsed) ? new Date(parsed).toISOString() : null,
          currentStatus: row.current_status_verification,
          currentStatusCheckedAt: row.current_status_checked_at,
          currentStatusMethod: sourceVerification?.current_status_method === SECTOR_CURRENT_STATUS_METHOD &&
            toIsoTimestamp(sourceVerification?.current_status_checked_at) === toIsoTimestamp(row.current_status_checked_at)
            ? sourceVerification.current_status_method : null
        }, now);
        const sourceKey = String(row.source_name || "").trim().toLowerCase();
        const selectedForSource = selectedSourceCounts.get(sourceKey) || 0;
        if (shouldRefresh && sourceKey && selectedForSource < perSourceRunLimit) {
          pending.push(row);
          selectedSourceCounts.set(sourceKey, selectedForSource + 1);
          if (pending.length >= limit) break;
        }
      }
      offset += page.length;
      if (page.length < pageSize) break;
    }

    let cursor = 0;
    let sourceVerified = 0;
    let currentStatusVerifiedOpen = 0;
    let currentStatusVerifiedNotOpen = 0;
    let currentStatusUpdated = 0;
    let updateErrors = 0;
    const results: Record<string, unknown>[] = [];
    const concurrency = 1;
    const workers = Array.from({ length: concurrency }, async () => {
      while (cursor < pending.length) {
        const row = pending[cursor++];
        const result = await inspect({ ...row, db });
        if (result.source_verified === true) sourceVerified++;
        if (result.current_status_updated === true) {
          currentStatusUpdated++;
          if (result.current_status_verification === "verified_open") currentStatusVerifiedOpen++;
          if (result.current_status_verification === "verified_not_open") currentStatusVerifiedNotOpen++;
        }
        if (result.outcome === "database_update_failed" || result.outcome === "source_run_persistence_failed") updateErrors++;
        results.push(result);
      }
    });
    await Promise.all(workers);

    const { count: deferredAggregateCount, error: deferredAggregateError } = await db.from("sector_opportunities")
      .select("id", { count: "exact", head: true })
      .eq("organization_id", ORG_ID)
      .eq("source_verified", false)
      .in("source_url", [...AGGREGATE_FEED_URLS]);
    const { count: remainingCount, error: countError } = await db.from("sector_opportunities")
      .select("id", { count: "exact", head: true })
      .eq("organization_id", ORG_ID)
      .eq("source_verified", false);
    return Response.json({
      ok: updateErrors === 0,
      verifier: "Velora sector opportunity source verifier",
      checked: results.length,
      source_verified: sourceVerified,
      current_status_updated: currentStatusUpdated,
      current_status_verified_open: currentStatusVerifiedOpen,
      current_status_verified_not_open: currentStatusVerifiedNotOpen,
      update_errors: updateErrors,
      remaining_unverified: countError ? null : remainingCount,
      deferred_aggregate_feed_records: deferredAggregateError ? null : deferredAggregateCount,
      results,
      note: "Aggregate export/list URLs remain in discovery but are deferred from per-listing title verification because they do not identify one record. source_verified still means only approved publisher reachability plus exact stored-title match. generic page phrases and dates are diagnostic only and never establish verified_open or verified_not_open; only source-specific record-level adapters may write those states. Reachability/title matching is source provenance only. This does not confirm eligibility or commercial legitimacy."
    }, { status: updateErrors ? 500 : 200 });
  })
};
