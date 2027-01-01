import { withSupabase } from "npm:@supabase/server@1";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const PROJECT_URL = "https://gecptrxvdjwdtlktmmry.supabase.co";
const corsHeaders = {
  "Access-Control-Allow-Origin": "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers": "apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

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
  return match ? decodeXml(match[1].trim()).replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim() : "";
}
function normalise(source: string, x: any) {
  if (source === "Remote OK") return { title: x.position, company: x.company, location: x.location || "Remote — verify eligible countries", url: x.url, tags: Array.isArray(x.tags) ? x.tags.join(", ") : "", date: x.date || "" };
  if (source === "Jobicy") return { title: x.jobTitle, company: x.companyName, location: x.jobGeo || "Remote — verify eligible countries", url: x.url, tags: [...(x.jobIndustry || []), ...(x.jobType || [])].join(", "), date: x.pubDate || "" };
  if (source === "Arbeitnow") return { title: x.title, company: x.company_name, location: x.location || "Remote — verify eligible countries", url: x.url, tags: Array.isArray(x.tags) ? x.tags.join(", ") : "", date: x.created_at || "" };
  return { title: x.title, company: x.companyName, location: Array.isArray(x.locationRestrictions) && x.locationRestrictions.length ? x.locationRestrictions.join(", ") : "Remote — verify eligible countries", url: x.applicationLink, tags: [...(x.category || []), x.employmentType || "", ...(x.parentCategories || [])].filter(Boolean).join(", "), date: x.pubDate || "" };
}
async function fetchJson(name: string, url: string, extract: (x: any) => any[]) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 12000);
  try {
    const response = await fetch(url, { headers: { "Accept": "application/json", "User-Agent": "VeloraOpportunityDesk/1.0" }, signal: controller.signal });
    if (!response.ok) throw new Error("HTTP " + response.status);
    const payload = await response.json();
    return { source: name, jobs: extract(payload).map((x: any) => normalise(name, x)).filter((j: any) => j.title && typeof j.url === "string" && (j.url.startsWith("https://") || j.url.startsWith("http://"))) };
  } catch (e) {
    return { source: name, jobs: [], error: e instanceof Error ? e.message : String(e) };
  } finally { clearTimeout(timer); }
}
async function fetchWwr() {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 12000);
  try {
    const response = await fetch("https://weworkremotely.com/remote-jobs.rss", {
      headers: { "Accept": "application/rss+xml, application/xml, text/xml", "User-Agent": "VeloraOpportunityDesk/1.0 (+https://odorhenry002.github.io/velora-intelligence-site/)" },
      signal: controller.signal,
    });
    if (!response.ok) throw new Error("HTTP " + response.status);
    const xml = await response.text();
    const jobs = [...xml.matchAll(/<item\b[^>]*>([\s\S]*?)<\/item>/gi)].map((m) => {
      const item = m[1], raw = rssTag(item, "title"), split = raw.match(/^(.+?):\s+(.+)$/);
      const location = [rssTag(item, "region"), rssTag(item, "country"), rssTag(item, "state")].filter(Boolean).join(", ") || "Remote — verify eligible countries";
      return { title: split ? split[2] : raw, company: split ? split[1] : "", location, url: rssTag(item, "link"), tags: [rssTag(item, "category"), rssTag(item, "skills")].filter(Boolean).join(", "), date: rssTag(item, "pubDate"), source: "We Work Remotely" };
    }).filter((j) => j.title && j.url.startsWith("https://"));
    return { source: "We Work Remotely", jobs };
  } catch (e) {
    return { source: "We Work Remotely", jobs: [], error: e instanceof Error ? e.message : String(e) };
  } finally { clearTimeout(timer); }
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
    const feeds = await Promise.all([
      fetchJson("Remote OK", "https://remoteok.com/api", (d) => Array.isArray(d) ? d.slice(1) : []),
      fetchJson("Jobicy", "https://jobicy.com/api/v2/remote-jobs?count=50", (d) => Array.isArray(d.jobs) ? d.jobs : []),
      fetchJson("Arbeitnow", "https://www.arbeitnow.com/api/job-board-api?page=1", (d) => Array.isArray(d.data) ? d.data.filter((x: any) => x.remote === true) : []),
      fetchJson("Himalayas", "https://himalayas.app/jobs/api?limit=20", (d) => Array.isArray(d.jobs) ? d.jobs : []),
      fetchWwr(),
    ]);
    const all = feeds.flatMap((f) => f.jobs.map((j: any) => ({ ...j, source: f.source })));
    const seen = new Set<string>();
    const unique = all.filter((j: any) => {
      if (seen.has(j.url)) return false;
      seen.add(j.url);
      return true;
    }).slice(0, 100);
    const payloads = unique.map((j: any) => ({
      organization_id: ORG_ID,
      title: String(j.title).slice(0, 240),
      category: "Remote job",
      organisation: String(j.company || j.source || "Employer not listed").slice(0, 240),
      country: String(j.location || "Remote — verify eligibility").slice(0, 240),
      source_url: j.url,
      skills: String(j.tags || "").slice(0, 2000) || null,
      notes: ("Scheduled public-feed discovery via " + j.source + ". Published: " + (j.date || "Not supplied") + ". Eligibility screen: " + (j.location || "Location not supplied") + ". Geographic restrictions and older publication dates are retained as screening evidence, not used to exclude discoveries. Remote labels are not proof of Nigeria eligibility; confirm country, contract, pay and deadline on the original listing. Source attribution: " + j.source + ".")
    }));
    let saved = 0;
    if (payloads.length) {
      const { data, error } = await ctx.supabaseAdmin
        .from("opportunities")
        .upsert(payloads, { onConflict: "organization_id,source_url", ignoreDuplicates: true })
        .select("id");
      if (error) return json({ error: "Database save failed", detail: error.message, feed_counts: feeds.map((f) => ({ source: f.source, count: f.jobs.length, error: f.error || null })) }, 500);
      saved = data?.length || 0;
    }
    return json({
      ok: true,
      fetched: all.length,
      unique_fresh_nonrestricted: unique.length,
      newly_saved: saved,
      existing_or_filtered: all.length - saved,
      feeds: feeds.map((f) => ({ source: f.source, count: f.jobs.length, error: f.error || null })),
      retrieved_at: new Date().toISOString(),
      note: "Public listings only. This job refresh does not submit applications or verify employer eligibility. WWR source attribution and original links are retained.",
    });
  }),
};
