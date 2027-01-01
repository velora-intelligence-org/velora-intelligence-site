import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { selectApprovedRemoteFeeds } from "../_shared/remote-source-rights.ts";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || "";

function canonicalJobUrl(value: unknown) {
  try {
    const u = new URL(String(value || ""));
    if (u.protocol !== "https:" || u.username || u.password) return "";
    u.hash = "";
    for (const key of [...u.searchParams.keys()]) {
      if (/^utm_/i.test(key) || /^(fbclid|gclid|dclid|mc_cid|mc_eid|_ga)$/i.test(key)) u.searchParams.delete(key);
    }
    u.searchParams.sort();
    if (u.pathname.length > 1) u.pathname = u.pathname.replace(/\/+$/, "");
    return u.href;
  } catch { return ""; }
}
function normalise(source: string, x: any) {
  if (source === "Remote OK") return {
    title: x.position, company: x.company, location: x.location || "Remote — verify eligible countries",
    url: x.url || "", tags: Array.isArray(x.tags) ? x.tags.join(", ") : "", date: x.date || "", source
  };
  if (source === "Jobicy") return {
    title: x.jobTitle, company: x.companyName, location: x.jobGeo || "Remote — verify eligible countries",
    url: x.url || "", tags: [...(x.jobIndustry || []), ...(x.jobType || [])].join(", "), date: x.pubDate || "", source
  };
  if (source === "Himalayas") return {
    title: x.title, company: x.companyName, location: Array.isArray(x.locationRestrictions) && x.locationRestrictions.length ? x.locationRestrictions.join(", ") : "Remote — verify eligible countries",
    url: x.applicationLink || "", tags: [...(x.category || []), x.employmentType || "", ...(x.parentCategories || [])].filter(Boolean).join(", "),
    date: x.pubDate || "", source, source_url: x.guid ? "https://himalayas.app/jobs/" + encodeURIComponent(String(x.guid)) : "https://himalayas.app/"
  };
  return {
    title: x.title, company: x.company_name, location: x.location || "Remote — verify eligible countries",
    url: x.url || "", tags: Array.isArray(x.tags) ? x.tags.join(", ") : "", date: x.created_at || "", source
  };
}
async function fetchFeed(name: string, url: string, extract: (x: any) => any[]) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 12000);
  try {
    const response = await fetch(url, { headers: { "Accept": "application/json", "User-Agent": "VeloraOpportunityDesk/1.0" }, signal: controller.signal });
    if (!response.ok) throw new Error("HTTP " + response.status);
    const payload = await response.json();
    return { source: name, jobs: extract(payload).map((x: any) => normalise(name, x)).filter((x: any) => x.title && canonicalJobUrl(x.url)) };
  } catch (e) {
    return { source: name, jobs: [], error: e instanceof Error ? e.message : String(e) };
  } finally { clearTimeout(timeout); }
}
function decodeXml(value: string) {
  return value
    .replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1")
    .replace(/&#(\d+);/g, (_m, n) => String.fromCodePoint(Number(n)))
    .replace(/&#x([0-9a-f]+);/gi, (_m, n) => String.fromCodePoint(parseInt(n, 16)))
    .replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"').replace(/&apos;/g, "'");
}
function rssTag(item: string, name: string) {
  const match = item.match(new RegExp("<" + name + "(?:\\s[^>]*)?>([\\s\\S]*?)</" + name + ">", "i"));
  if (!match) return "";
  return decodeXml(match[1].trim()).replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
}
Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") || "";
  const cors = veloraCorsHeaders(origin, "POST, OPTIONS");
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return json({ error: "Origin not allowed" }, 403);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const auth = req.headers.get("Authorization") || "";
  if (!auth.startsWith("Bearer ")) return json({ error: "Sign in is required." }, 401);
  const url = Deno.env.get("SUPABASE_URL");
  const anon = _publishable;
  if (!url || !anon) return json({ error: "Function configuration unavailable." }, 503);

  try {
    const db = createClient(url, anon, {
      global: { headers: { Authorization: auth } },
      auth: { persistSession: false, autoRefreshToken: false }
    });
    const { data: userData, error: userError } = await db.auth.getUser();
    if (userError || !userData.user) return json({ error: "Session invalid or expired. Sign in again." }, 401);

    const { data: memberships, error: membershipError } = await db
      .from("organization_members")
      .select("organization_id,organizations(name)")
      .eq("user_id", userData.user.id)
      .order("created_at", { ascending: true });
    if (membershipError) throw membershipError;
    if (!memberships?.length) return json({ error: "No workspace membership found." }, 403);
    const membership = memberships.find((x: any) =>
      String(x.organizations?.name || "").trim() === "VELORA INTELLIGENCE"
    );
    if (!membership) return json({ error: "VELORA INTELLIGENCE workspace membership required." }, 403);

    const { data: registry, error: registryError } = await db
      .from("sector_source_registry")
      .select("source_name,source_url,enabled,health_status,rights_status,access_mode")
      .eq("organization_id", membership.organization_id)
      .eq("enabled", true)
      .eq("rights_status", "open_data")
      .eq("health_status", "healthy");
    if (registryError) throw registryError;

    const body = await req.json();
    // The exact-name + exact-URL + public-no-key allowlist is checked before any publisher request.
    const approved = selectApprovedRemoteFeeds(registry || []);
    const feeds = await Promise.all(approved.map((row) => {
      if (row.source_name === "Jobicy") {
        return fetchFeed("Jobicy", row.source_url, (payload) =>
          Array.isArray(payload.jobs) ? payload.jobs : Array.isArray(payload.data) ? payload.data : []
        );
      }
      return fetchFeed("Himalayas", row.source_url, (payload) =>
        Array.isArray(payload.jobs) ? payload.jobs : []
      );
    }));

    const all = feeds.flatMap((feed) => feed.jobs);
    const sourceOrdered: any[] = [];
    const maxFeedLength = Math.max(0, ...feeds.map((feed) => feed.jobs.length));
    for (let i = 0; i < maxFeedLength; i++) {
      for (const feed of feeds) if (feed.jobs[i]) sourceOrdered.push(feed.jobs[i]);
    }

    const keyword = String(body.keyword || "").trim().toLowerCase().slice(0, 100);
    const location = String(body.location || "").trim().toLowerCase().slice(0, 80);
    const limit = Math.min(100, Math.max(10, Number(body.limit || 60)));
    const seen = new Set<string>();
    const filtered = sourceOrdered.filter((job: any) => {
      const canonical = canonicalJobUrl(job.url);
      if (!canonical || seen.has(canonical)) return false;
      seen.add(canonical);
      job.url = canonical;
      const haystack = [job.title, job.company, job.location, job.tags, job.source].join(" ").toLowerCase();
      return (!keyword || keyword.split(/\\s+/).every((term) => haystack.includes(term))) &&
        (!location || haystack.includes(location) || /worldwide|anywhere|global/i.test(job.location));
    }).slice(0, limit);

    return json({
      count: filtered.length,
      total_before_filters: all.length,
      results: filtered,
      feeds: feeds.map((feed) => ({ source: feed.source, count: feed.jobs.length, error: feed.error || null })),
      retrieved_at: new Date().toISOString(),
      note: "Only exact Jobicy and Himalayas feed URLs with current registry state enabled, healthy and open_data are queried. Remote OK, Arbeitnow and We Work Remotely are excluded until their exact source permissions are separately reviewed and approved. Confirm country eligibility, current availability, deadlines, pay and the official application route on the original listing. No applications are submitted."
    });
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : "Discovery failed." }, 502);
  }
});
