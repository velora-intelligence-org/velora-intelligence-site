import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const ALLOWED_ORIGINS = new Set([
  "https://velora-intelligence-site.vercel.app",
  "https://odorhenry002.github.io",
  "https://velora-intelligence-org.github.io"
]);
function corsHeaders(req: Request): HeadersInit {
  const origin = req.headers.get("origin") ?? "";
  return {
    ...(ALLOWED_ORIGINS.has(origin) ? { "Access-Control-Allow-Origin": origin } : {}),
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin"
  };
}
const json = (req: Request, body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders(req), "Content-Type": "application/json" } });

function isPublicHttps(raw: string): URL | null {
  try {
    const u = new URL(raw);
    if (u.protocol !== "https:" || u.username || u.password) return null;
    const h = u.hostname.toLowerCase();
    if (h === "localhost" || h.endsWith(".localhost") || h.endsWith(".local") ||
        h === "127.0.0.1" || h === "::1" || /^10\./.test(h) ||
        /^192\.168\./.test(h) || /^169\.254\./.test(h) ||
        /^172\.(1[6-9]|2\d|3[01])\./.test(h)) return null;
    return u;
  } catch { return null; }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    if (!ALLOWED_ORIGINS.has(req.headers.get("origin") ?? "")) {
      return new Response("Origin not allowed.", { status: 403 });
    }
    return new Response("ok", { headers: corsHeaders(req) });
  }
  if (req.method !== "POST") return json(req, { error: "POST required." }, 405);
  if (!ALLOWED_ORIGINS.has(req.headers.get("origin") ?? "")) return json(req, { error: "Origin not allowed." }, 403);

  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json(req, { error: "A signed-in Velora session is required." }, 401);
  const projectUrl = Deno.env.get("SUPABASE_URL") ?? "https://gecptrxvdjwdtlktmmry.supabase.co";
  const publicKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? (() => {
    try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}").default ?? ""; } catch { return ""; }
  })();
  if (!publicKey || !serviceKey) return json(req, { error: "Server-side Supabase credentials are not configured." }, 503);

  const userDb = createClient(projectUrl, publicKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: auth } }
  });
  const { data: userData, error: userError } = await userDb.auth.getUser(auth.slice(7));
  if (userError || !userData.user) return json(req, { error: "Session could not be authenticated." }, 401);

  const admin = createClient(projectUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  try {
    const { data: memberships, error: memberError } = await userDb.from("organization_members")
      .select("organization_id,organizations(name)").eq("user_id", userData.user.id);
    if (memberError) throw memberError;
    if (!memberships?.length) return json(req, { error: "No organisation membership found." }, 403);
    const membership = memberships.find((m: any) => String(m.organizations?.name ?? "").trim() === "VELORA INTELLIGENCE") ?? memberships[0];
    const organizationId = membership.organization_id;
    const body = await req.json().catch(() => ({}));
    const limit = Math.max(1, Math.min(10, Number.isFinite(Number(body?.limit)) ? Math.floor(Number(body.limit)) : 5));

    const { data: rows, error: queryError } = await admin.from("opportunities")
      .select("id,title,source_url,source_verification_status,source_checked_at,evidence_metadata,eligibility_status,deadline_status")
      .eq("organization_id", organizationId)
      .not("source_url", "is", null)
      .in("source_verification_status", ["discovered_unverified","source_check_required","source_unavailable"])
      .order("source_checked_at", { ascending: true, nullsFirst: true })
      .limit(limit);
    if (queryError) throw queryError;

    const results = [];
    for (const row of rows ?? []) {
      const url = isPublicHttps(String(row.source_url ?? ""));
      if (!url) {
        results.push({ id: row.id, title: row.title, outcome: "skipped_unsafe_or_non_https_url" });
        continue;
      }
      let httpStatus: number | null = null;
      let outcome = "check_inconclusive";
      let detail = "";
      let contentType = "";
      let pageText = "";
      let titleMatch: boolean | null = null;
      let statusSignals: string[] = [];
      let deadlineEvidence: string[] = [];
      let eligibilityEvidence: string[] = [];
      try {
        const response = await fetch(url.toString(), {
          method: "GET",
          redirect: "manual",
          headers: { "User-Agent": "VeloraSourceEvidenceBot/1.0 (+https://odorhenry002.github.io/velora-intelligence-site/)", "Accept": "text/html,application/xhtml+xml,application/pdf,*/*", "Range": "bytes=0-65535" },
          signal: AbortSignal.timeout(12000)
        });
        httpStatus = response.status;
        contentType = response.headers.get("content-type") ?? "";
        if (httpStatus >= 200 && httpStatus < 300 && (contentType.includes("text/html") || contentType.includes("application/xhtml+xml"))) {
          const reader = response.body?.getReader();
          if (reader) {
            const chunks: Uint8Array[] = [];
            let total = 0;
            while (total < 98304) {
              const part = await reader.read();
              if (part.done) break;
              const chunk = part.value.subarray(0, 98304 - total);
              chunks.push(chunk); total += chunk.length;
              if (chunk.length < part.value.length) break;
            }
            await reader.cancel().catch(() => {});
            const bytes = new Uint8Array(total);
            let offset = 0;
            for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
            pageText = new TextDecoder("utf-8", { fatal: false }).decode(bytes)
              .replace(/<script[\s\S]*?<\/script>/gi, " ")
              .replace(/<style[\s\S]*?<\/style>/gi, " ")
              .replace(/<[^>]+>/g, " ")
              .replace(/&nbsp;|&#160;/gi, " ")
              .replace(/&amp;/gi, "&").replace(/&quot;/gi, '"').replace(/&#39;|&apos;/gi, "'")
              .replace(/\s+/g, " ").trim();
          }
        } else {
          await response.body?.cancel().catch(() => {});
        }
        if (httpStatus === 404 || httpStatus === 410) {
          outcome = "source_unavailable";
          detail = "Original URL returned a not-found or gone response. This does not prove the opportunity itself is closed; check the publisher's current notice page.";
        } else if (httpStatus >= 200 && httpStatus < 300) {
          outcome = "page_reachable_not_verified";
          detail = "Original URL responded successfully. Limited HTML text was inspected where available; signals are clues only, not proof the listing is active or closed.";
        } else if (httpStatus >= 300 && httpStatus < 400) {
          outcome = "redirect_not_followed";
          detail = "Publisher returned a redirect. It was not followed automatically; inspect the destination before treating the source as verified.";
        } else {
          detail = "The source returned HTTP " + httpStatus + ". This may reflect access controls, throttling or a temporary error; no closure conclusion was made.";
        }
        const normalizedText = pageText.toLowerCase().replace(/[^a-z0-9]+/g, " ");
        const normalizedTitle = String(row.title ?? "").toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
        titleMatch = normalizedTitle.length >= 8 && normalizedText.includes(normalizedTitle);
        statusSignals = [
          "no longer accepting applications", "position has been filled",
          "this position has been filled", "job is no longer available",
          "applications are closed", "tender has been cancelled",
          "procurement has been cancelled", "vacancy is closed"
        ].filter(signal => normalizedText.includes(signal));
        // Capture short, source-grounded snippets only; these are clues, never automatic decisions.
        const deadlineTerms = /(?:application deadline|submission deadline|deadline for (?:applications|submission|submitting)|closing date|date of closing|closing time|tender (?:closes|deadline|submission)|applications? (?:close|closes|must be received)|apply before|no later than|last date to apply|due date|deadline)/ig;
        // Numeric day/month dates are deliberately captured as ambiguous candidates, never parsed into a confirmed date.
        const dateTerms = /(?:\b\d{1,2}\s+(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+\d{4}\b|\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+\d{1,2},?\s+\d{4}\b|\b\d{4}-\d{2}-\d{2}\b|\b\d{1,2}[/. -]\d{1,2}[/. -]\d{4}\b)/ig;
        let termMatch: RegExpExecArray | null;
        while ((termMatch = deadlineTerms.exec(pageText)) !== null && deadlineEvidence.length < 8) {
          const context = pageText.slice(Math.max(0, termMatch.index - 100), Math.min(pageText.length, termMatch.index + 180));
          const dates = context.match(dateTerms) || [];
          deadlineEvidence.push(context.replace(/\s+/g, " ").trim().slice(0, 280) + (dates.length ? " [date candidates (numeric formats may be ambiguous): " + dates.join(", ") + "]" : " [no explicit date candidate nearby]"));
        }
        const eligibilityTerms = /(?:eligible countries|countries eligible|must be based in|residents of|work authorization|right to work|citizenship|nationality|location restrictions|hiring countries|open to applicants in|applicants must reside|worldwide applicants|open worldwide|remote worldwide|anywhere in the world|global remote|remote[- ]friendly countries|must reside in|only applicants from|applications? from [a-z][a-z ,&-]{2,60} (?:are )?(?:accepted|eligible))/ig;
        while ((termMatch = eligibilityTerms.exec(pageText)) !== null && eligibilityEvidence.length < 8) {
          eligibilityEvidence.push(pageText.slice(Math.max(0, termMatch.index - 80), Math.min(pageText.length, termMatch.index + 200)).replace(/\s+/g, " ").trim().slice(0, 280));
        }
      } catch (error) {
        detail = error instanceof Error ? error.message.slice(0, 500) : "Network check failed.";
      }

      const checkedAt = new Date().toISOString();
      const prior = row.evidence_metadata && typeof row.evidence_metadata === "object" ? row.evidence_metadata : {};
      const history = Array.isArray(prior.verification_checks) ? prior.verification_checks : [];
      const check = { checked_at: checkedAt, method: "official_page_http_and_html_signal_probe", http_status: httpStatus, outcome, detail, content_type: contentType || null, title_match: titleMatch, closure_signals: statusSignals, deadline_evidence: deadlineEvidence, eligibility_evidence: eligibilityEvidence, inspected_text_chars: pageText.length };
      const nextStatus = outcome === "source_unavailable" ? "source_unavailable" : "source_check_required";
      const patch: Record<string, unknown> = {
        source_verification_status: nextStatus,
        source_checked_at: checkedAt,
        source_check_method: "official_page_http_and_html_signal_probe",
        source_http_status: httpStatus,
        source_verification_notes: detail + " Title text match: " + titleMatch + ". Possible closure language: " + statusSignals.join("; ") + ".",
        evidence_metadata: { ...prior, verification_checks: [...history, check].slice(-20) },
        updated_at: checkedAt
      };
      // Populate only the first-pass evidence states; never overwrite a prior human/verified decision.
      if (deadlineEvidence.length && (row.deadline_status === "unknown" || row.deadline_status == null)) {
        patch.deadline_status = "evidence_found_unconfirmed";
        patch.deadline_checked_at = checkedAt;
      }
      if (eligibilityEvidence.length && (row.eligibility_status === "unknown" || row.eligibility_status == null)) {
        patch.eligibility_status = "evidence_found_unconfirmed";
        patch.eligibility_checked_at = checkedAt;
        patch.eligibility_evidence = eligibilityEvidence.join("\\n").slice(0, 4000);
      }
      const { error: updateError } = await admin.from("opportunities").update(patch)
        .eq("id", row.id).eq("organization_id", organizationId);
      results.push({ id: row.id, title: row.title, outcome: updateError ? "database_update_failed" : outcome, http_status: httpStatus, title_match: titleMatch, possible_closure_signals: statusSignals, deadline_evidence: deadlineEvidence, eligibility_evidence: eligibilityEvidence, inspected_text_chars: pageText.length, detail: updateError?.message ?? detail });
    }
    return json(req, {
      ok: true, checked: results.length, organization_id: organizationId, results,
      limitation: "This worker checks original-URL reachability and extracts limited HTML text signals (up to 96 KiB). Title matches, closure phrases, deadline snippets and eligibility snippets are evidence clues only: dates are not normalized or validated, and it does not declare a listing active or closed, follow redirects, verify employer identity, or confirm eligibility/deadline."
    });
  } catch (error) {
    return json(req, { error: error instanceof Error ? error.message : "Verification run failed." }, 500);
  }
});
