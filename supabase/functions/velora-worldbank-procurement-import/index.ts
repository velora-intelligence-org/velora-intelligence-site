const cors = {
  "Access-Control-Allow-Origin": "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin"
};

Deno.serve((req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405, headers: cors });
  return Response.json({
    ok: false,
    retired: true,
    error: "World Bank legacy importer is retired. Use the authenticated discovery dispatcher, which invokes the protected scheduled importer."
  }, { status: 410, headers: cors });
});
