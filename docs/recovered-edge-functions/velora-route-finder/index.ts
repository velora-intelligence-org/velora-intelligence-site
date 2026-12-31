import { withSupabase } from "npm:@supabase/server@1";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const json = (body: unknown, status = 200) => Response.json(body, { status });

const BAD_LOCAL = /^(no-?reply|do-?not-?reply|privacy|legal|press|media|accessibility|application-assistance|assistance|helpdesk|help|abuse|security|webmaster|postmaster|dpo|gdpr|unsubscribe|billing|invoice)/i;
const HELP_CONTEXT = /(accommodation|disabilit|accessib|assistance with (the|your) application|technical (issue|difficult|problem)|trouble (with|applying))/i;
const APPLY1 = /(send|submit|forward|e-?mail|mail)[^.\n]{0,120}(application|cv|resume|résumé|proposal|expression[s]? of interest|eoi|bid|quotation|tender|offer|candidature|bewerbung)/i;
const APPLY2 = /(apply|applications?)[^.\n]{0,60}(to|at|via|by e-?mail|per e-?mail)/i;
const EMAIL_RE = /[a-z0-9._%+-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)+/gi;

function blockedHost(h: string) {
  return !h.includes(".") || /^(localhost|127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|0\.)/.test(h) || h.startsWith("[");
}

async function fetchPageText(url: string) {
  const u = new URL(url);
  if (u.protocol !== "https:" || blockedHost(u.hostname)) throw new Error("URL not allowed");
  const r = await fetch(url, {
    headers: { "User-Agent": "VeloraRouteFinder/1.0 (contact: odorhenry56@gmail.com)", "Accept": "text/html,text/plain" },
    signal: AbortSignal.timeout(12000), redirect: "follow"
  });
  if (!r.ok) throw new Error("HTTP " + r.status);
  const ct = r.headers.get("content-type") || "";
  if (!/text\/(html|plain)/i.test(ct)) throw new Error("Unsupported content type");
  let html = (await r.text()).slice(0, 500000);
  html = html.replace(/<a[^>]+href=["']mailto:([^"'?]+)[^>]*>([\s\S]*?)<\/a>/gi, " $2 $1 ")
    .replace(/<script[\s\S]*?<\/script>/gi, " ").replace(/<style[\s\S]*?<\/style>/gi, " ")
    .replace(/<[^>]+>/g, " ").replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&#64;|&commat;/g, "@")
    .replace(/\s+/g, " ");
  return html;
}

function findApplyEmail(text: string) {
  for (const m of text.matchAll(EMAIL_RE)) {
    const email = m[0].toLowerCase();
    const local = email.split("@")[0];
    if (BAD_LOCAL.test(local) || /\.(png|jpg|gif|svg|webp)$/i.test(email)) continue;
    const idx = m.index || 0;
    const ctx = text.slice(Math.max(0, idx - 160), idx + email.length + 80);
    if (HELP_CONTEXT.test(ctx)) continue;
    if (APPLY1.test(ctx) || APPLY2.test(ctx)) return { email, evidence: ctx.trim().slice(0, 300) };
  }
  return null;
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return json({ error: "POST required" }, 405);
    const db = ctx.supabaseAdmin;
    const { data: rows } = await db.from("velora_service_proposals").select("id,opportunity_id")
      .eq("organization_id", ORG_ID).eq("status", "draft").eq("route", "no_verified_route_yet").is("route_checked_at", null)
      .order("created_at", { ascending: true }).limit(3);
    const results: unknown[] = [];
    for (const row of rows || []) {
      const now = new Date().toISOString();
      try {
        const { data: opp } = await db.from("sector_opportunities").select("id,source_url").eq("id", row.opportunity_id).eq("organization_id", ORG_ID).maybeSingle();
        if (!opp?.source_url) throw new Error("No source URL on the opportunity");
        const text = await fetchPageText(opp.source_url);
        const found = findApplyEmail(text);
        if (found) {
          await db.from("velora_service_proposals").update({
            route: "email", route_verified: true, route_email: found.email, route_evidence: found.evidence,
            route_checked_at: now, route_note: "apply_by_email_instruction_found_on_source_page", status: "ready_for_review", updated_at: now
          }).eq("id", row.id).eq("status", "draft");
          results.push({ id: row.id, route: "email", email: found.email });
        } else {
          await db.from("velora_service_proposals").update({ route_checked_at: now, route_note: "no_apply_email_found_portal_or_listing_only", updated_at: now }).eq("id", row.id);
          results.push({ id: row.id, route: "none_found" });
        }
      } catch (e) {
        await db.from("velora_service_proposals").update({ route_checked_at: now, route_note: "page_check_failed: " + String((e as Error).message || e).slice(0, 150), updated_at: now }).eq("id", row.id);
        results.push({ id: row.id, route: "check_failed" });
      }
    }
    return json({ ok: true, checked: results.length, results, note: "Reads public source pages only. Nothing was sent." });
  })
};
