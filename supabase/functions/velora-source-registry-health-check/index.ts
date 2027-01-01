import { withSupabase } from "npm:@supabase/server@1";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const TIMEOUT_MS = 10000;
const MAX_PROBE_BYTES = 2048;
const MAX_LIMIT = 40;
const CHECKABLE_ACCESS_MODES = new Set(["public_no_key"]);

async function probe(urlValue: string, sourceName: string, accessMode: string) {
  let url: URL;
  try { url = new URL(urlValue); } catch { return { status: "degraded", error: "Invalid source URL." }; }
  if (url.protocol !== "https:" || url.username || url.password ||
      /^(localhost|.*\.localhost|.*\.local)$/i.test(url.hostname) ||
      /^\d{1,3}(\.\d{1,3}){3}$/.test(url.hostname)) {
    return { status: "degraded", error: "Unsafe or unsupported source URL; no request made." };
  }
  const headers = {
    "User-Agent": "VeloraSourceRegistryHealthCheck/1.0 (+https://odorhenry002.github.io/velora-intelligence-site/)",
    "Accept": "application/json,application/xml,text/xml,text/html,text/plain,text/csv,application/pdf,*/*;q=0.5"
  };
  try {
    let response: Response;
    let method = "GET";
    if (/Grants.gov Applicant Search API/i.test(sourceName)) {
      method = "POST";
      response = await fetch(url.toString(), {
        method,
        redirect: "manual",
        headers: { ...headers, "Content-Type": "application/json" },
        body: JSON.stringify({ rows: 1, oppStatuses: "posted" }),
        signal: AbortSignal.timeout(TIMEOUT_MS)
      });
    } else if (/TED Europe public procurement API/i.test(sourceName)) {
      method = "POST";
      response = await fetch(url.toString(), {
        method,
        redirect: "manual",
        headers: { ...headers, "Content-Type": "application/json" },
        body: JSON.stringify({
          query: "PD>=2026-12-01",
          limit: 1,
          fields: ["publication-number", "publication-date", "title"]
        }),
        signal: AbortSignal.timeout(TIMEOUT_MS)
      });
    } else if (accessMode === "manual") {
      method = "HEAD";
      response = await fetch(url.toString(), {
        method,
        redirect: "manual",
        headers,
        signal: AbortSignal.timeout(TIMEOUT_MS)
      });
      if (response.status === 405 || response.status === 501) {
        await response.body?.cancel().catch(() => {});
        method = "GET_RANGE_PROBE";
        response = await fetch(url.toString(), {
          method: "GET",
          redirect: "manual",
          headers: { ...headers, "Range": "bytes=0-0" },
          signal: AbortSignal.timeout(TIMEOUT_MS)
        });
      }
    } else {
      response = await fetch(url.toString(), {
        method: "GET",
        redirect: "manual",
        headers,
        signal: AbortSignal.timeout(TIMEOUT_MS)
      });
    }
    const contentType = (response.headers.get("content-type") || "").toLowerCase();
    const statusCode = response.status;
    let bytesRead = 0;
    if (method !== "HEAD" && response.body && statusCode >= 200 && statusCode < 300 && statusCode !== 204) {
      const reader = response.body.getReader();
      try {
        while (bytesRead < MAX_PROBE_BYTES) {
          const part = await reader.read();
          if (part.done) break;
          bytesRead += part.value.byteLength;
        }
      } finally {
        await reader.cancel().catch(() => {});
      }
    } else {
      await response.body?.cancel().catch(() => {});
    }
    if ((statusCode === 200 || statusCode === 202 || statusCode === 204 || statusCode === 206) &&
        (method === "HEAD" || statusCode === 204 || bytesRead > 0)) {
      return { status: "healthy", error: null, http_status: statusCode, method, content_type: contentType || null, bytes_probed: bytesRead };
    }
    if (statusCode === 401) return { status: "auth_required", error: "HTTP 401; authentication is required.", http_status: statusCode, method };
    if (statusCode === 429) return { status: "rate_limited", error: "HTTP 429; source rate limit reached. Respect the publisher retry guidance.", http_status: statusCode, method };
    if (statusCode >= 300 && statusCode < 400) return { status: "degraded", error: "HTTP " + statusCode + "; redirect requires a human review.", http_status: statusCode, method };
    if (statusCode === 403) return { status: "degraded", error: "HTTP 403; access denied. No access control was bypassed.", http_status: statusCode, method };
    return { status: "degraded", error: "HTTP " + statusCode + "; source did not return a usable successful response.", http_status: statusCode, method, content_type: contentType || null };
  } catch (error) {
    return { status: "degraded", error: error instanceof Error ? error.message.slice(0, 350) : "Network check failed." };
  }
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });
    let body: { limit?: number } = {};
    try { body = await req.json(); } catch { /* empty body uses default */ }
    const limit = Math.max(1, Math.min(MAX_LIMIT, Number.isFinite(Number(body.limit)) ? Math.floor(Number(body.limit)) : MAX_LIMIT));
    const db = ctx.supabaseAdmin;
    const { data: rows, error } = await db.from("sector_source_registry")
      .select("id,source_name,source_url,access_mode,health_status,rights_status,permitted_fields")
      .eq("organization_id", ORG_ID)
      .eq("health_status", "not_tested")
      .eq("enabled", false)
      .eq("access_mode", "public_no_key")
      .in("rights_status", ["open_data", "permission_granted", "licensed"])
      .order("source_name", { ascending: true })
      .limit(200);
    if (error) return Response.json({ error: error.message }, { status: 500 });
    const all = rows || [];
    const checkable = all.filter((row: any) => CHECKABLE_ACCESS_MODES.has(String(row.access_mode)) && Array.isArray(row.permitted_fields) && row.permitted_fields.length > 0);
    const selected = checkable.slice(0, limit);
    const { count: skippedManual } = await db.from("sector_source_registry")
      .select("id", { count: "exact", head: true })
      .eq("organization_id", ORG_ID)
      .eq("access_mode", "manual")
      .eq("enabled", false)
      .eq("health_status", "not_tested");
    const skippedAuth = all.filter((row: any) => ["api_key_required", "oauth_required", "licensed"].includes(String(row.access_mode))).length;
    const results: any[] = [];
    let cursor = 0;
    const workers = Array.from({ length: 4 }, async () => {
      while (cursor < selected.length) {
        const row = selected[cursor++];
        const checked = await probe(row.source_url, row.source_name, row.access_mode);
        const checkedAt = new Date().toISOString();
        const { error: updateError } = await db.from("sector_source_registry").update({
          health_status: checked.status,
          last_checked_at: checkedAt,
          last_error: checked.error || null,
          updated_at: checkedAt
        }).eq("id", row.id).eq("organization_id", ORG_ID).eq("enabled", false);
        results.push({
          source_name: row.source_name,
          access_mode: row.access_mode,
          outcome: updateError ? "database_update_failed" : checked.status,
          http_status: checked.http_status ?? null,
          content_type: checked.content_type ?? null,
          bytes_probed: checked.bytes_probed ?? null,
          detail: updateError?.message || checked.error || "Public endpoint returned a successful response."
        });
      }
    });
    await Promise.all(workers);
    return Response.json({
      ok: results.every((x) => x.outcome !== "database_update_failed"),
      checked: results.length,
      healthy: results.filter((x) => x.outcome === "healthy").length,
      degraded: results.filter((x) => x.outcome === "degraded").length,
      auth_required: results.filter((x) => x.outcome === "auth_required").length,
      manual_sources_probed: 0,
      skipped_manual_only: skippedManual ?? 0,
      skipped_authorized_or_licensed: skippedAuth,
      remaining_public_no_key_not_tested: Math.max(0, checkable.length - selected.length),
      enabled_sources_changed: 0,
      results,
      note: "HTTP reachability probe only. Only disabled public_no_key sources with approved rights and non-empty permitted fields are probed. Manual-only, unreviewed, and credentialed sources are never fetched. This does not confirm notice status, deadline or eligibility, and never enables a source."
    });
  })
};
