import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";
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