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
async function fetchWeWorkRemotely() {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 12000);
  try {
    const response = await fetch("https://weworkremotely.com/remote-jobs.rss", {
      headers: { "Accept": "application/rss+xml, application/xml, text/xml", "User-Agent": "VeloraOpportunityDesk/1.0 (+https://odorhenry002.github.io/velora-intelligence-site/)" },
      signal: controller.signal
    });
    if (!response.ok) throw new Error("HTTP " + response.status);
    const xml = await response.text();
    const jobs = [...xml.matchAll(/<item\b[^>]*>([\s\S]*?)<\/item>/gi)].map(match => {
      const item = match[1];
      const rawTitle = rssTag(item, "title");
      const split = rawTitle.match(/^(.+?):\s+(.+)$/);
      const region = rssTag(item, "region");
      const country = rssTag(item, "country");
      const state = rssTag(item, "state");
      const location = [region, country, state].filter(Boolean).join(", ") || "Remote — verify eligible countries";
      const category = rssTag(item, "category");
      const skills = rssTag(item, "skills");
      const link = rssTag(item, "link");
      return {
        title: split ? split[2] : rawTitle,
        company: split ? split[1] : "",
        location,
        url: link,
        tags: [category, skills].filter(Boolean).join(", "),
        date: rssTag(item, "pubDate"),
        source: "We Work Remotely",
        source_url: "https://weworkremotely.com"
      };
    }).filter((job: any) => job.title && /^https?:\/\//i.test(job.url));
    return { source: "We Work Remotely", jobs };
  } catch (e) {
    return { source: "We Work Remotely", jobs: [], error: e instanceof Error ? e.message : String(e) };
  } finally {
    clearTimeout(timeout);
  }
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
    const verify = await fetch(url + "/auth/v1/user", { headers: { apikey: anon, Authorization: auth } });
    if (!verify.ok) return json({ error: "Session invalid or expired. Sign in again." }, 401);
    const body = await req.json();
    const keyword = String(body.keyword || "").trim().toLowerCase().slice(0, 100);
    const location = String(body.location || "").trim().toLowerCase().slice(0, 80);
    const limit = Math.min(100, Math.max(10, Number(body.limit || 60)));
    const feeds = await Promise.all([
      fetchFeed("Remote OK", "https://remoteok.com/api", d => Array.isArray(d) ? d.slice(1) : []),
      fetchFeed("Jobicy", "https://jobicy.com/api/v2/remote-jobs?count=50", d => Array.isArray(d.jobs) ? d.jobs : []),
      fetchFeed("Arbeitnow", "https://www.arbeitnow.com/api/job-board-api?page=1", d => Array.isArray(d.data) ? d.data.filter((x: any) => x.remote === true) : []),
      fetchFeed("Himalayas", "https://himalayas.app/jobs/api?limit=20", d => Array.isArray(d.jobs) ? d.jobs : []),
      fetchWeWorkRemotely()
    ]);
    const all = feeds.flatMap(x => x.jobs);
    const seen = new Set<string>();
    const filtered = all.filter((j: any) => {
      const canonical = canonicalJobUrl(j.url);
      if (!canonical || seen.has(canonical)) return false;
      seen.add(canonical);
      j.url = canonical;
      const haystack = [j.title, j.company, j.location, j.tags, j.source].join(" ").toLowerCase();
      return (!keyword || keyword.split(/\s+/).every(term => haystack.includes(term))) &&
        (!location || haystack.includes(location) || /worldwide|anywhere|global/i.test(j.location));
    }).slice(0, limit);
    return json({
      count: filtered.length, total_before_filters: all.length, results: filtered,
      feeds: feeds.map(x => ({ source: x.source, count: x.jobs.length, error: x.error || null })),
      retrieved_at: new Date().toISOString(),
      note: "Public listings only. Himalayas results use their applicationLink. We Work Remotely items come from its public RSS feed; show source attribution and link back to We Work Remotely and the original listing. Listings must not be republished as original content. Confirm country eligibility explicitly: generic remote labels do not prove the role accepts the searched country. Keyword terms are matched together. Confirm deadlines, pay and employer on the original page. No applications are submitted."
    });
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : "Discovery failed." }, 502);
  }
});