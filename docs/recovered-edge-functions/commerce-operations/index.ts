import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const ORIGIN = "https://odorhenry002.github.io";
const cors = {
  "Access-Control-Allow-Origin": ORIGIN,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

function env(name: string): string { return Deno.env.get(name) || ""; }
function secretKey(): string {
  const direct = env("SUPABASE_SECRET_KEY") || env("SUPABASE_SERVICE_ROLE_KEY");
  if (direct) return direct;
  try { return String(JSON.parse(env("SUPABASE_SECRET_KEYS") || "{}").default || ""); }
  catch { return ""; }
}
function publishableKey(): string {
  const direct = env("SUPABASE_PUBLISHABLE_KEY") || env("SUPABASE_ANON_KEY");
  if (direct) return direct;
  try { return String(JSON.parse(env("SUPABASE_PUBLISHABLE_KEYS") || "{}").default || ""); }
  catch { return ""; }
}
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "POST required." }, 405);
  if (req.headers.get("origin") !== ORIGIN) return reply({ error: "Origin not allowed." }, 403);

  const url = env("SUPABASE_URL");
  const pub = publishableKey();
  const secret = secretKey();
  if (!url || !pub || !secret) return reply({ error: "Server configuration is incomplete." }, 503);

  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return reply({ error: "Sign in to Velora first." }, 401);
  const userClient = createClient(url, pub, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: authorization } },
  });
  const token = authorization.slice(7);
  const { data: userData, error: userError } = await userClient.auth.getUser(token);
  if (userError || !userData.user) return reply({ error: "Your session is invalid or expired. Sign in again." }, 401);

  let body: any;
  try { body = await req.json(); } catch { return reply({ error: "Invalid JSON body." }, 400); }
  const organizationId = String(body?.organization_id || "").trim();
  if (!uuid.test(organizationId)) return reply({ error: "A valid Velora workspace ID is required." }, 400);

  const admin = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: org, error: orgError } = await admin.from("organizations")
    .select("id, owner_id").eq("id", organizationId).maybeSingle();
  if (orgError) return reply({ error: "Could not verify workspace access." }, 500);
  if (!org) return reply({ error: "Workspace not found." }, 404);

  const { data: membership, error: membershipError } = await admin.from("organization_members")
    .select("role").eq("organization_id", organizationId).eq("user_id", userData.user.id).maybeSingle();
  if (membershipError) return reply({ error: "Could not verify workspace membership." }, 500);
  const role = String(membership?.role || "").toLowerCase();
  const allowed = org.owner_id === userData.user.id || ["owner", "admin"].includes(role);
  if (!allowed) return reply({ error: "Only the workspace owner or an administrator can manage commerce integrations." }, 403);

  const action = String(body?.action || "overview").trim().toLowerCase();
  if (action === "overview") {
    const [connections, jobs, products, variants, locations, inventory] = await Promise.all([
      admin.schema("private").from("commerce_provider_connections")
        .select("id, provider, display_name, external_account_ref, connection_status, granted_scopes, provider_region, last_sync_at, last_error_code, last_error_at, created_at")
        .eq("organization_id", organizationId).order("created_at", { ascending: false }).limit(100),
      admin.schema("private").from("commerce_sync_jobs")
        .select("id, connection_id, job_type, direction, job_status, attempts, max_attempts, priority, available_at, started_at, completed_at, last_error_code, created_at, lease_expires_at, dead_lettered_at")
        .eq("organization_id", organizationId).order("created_at", { ascending: false }).limit(100),
      admin.schema("private").from("commerce_products").select("id", { count: "exact", head: true }).eq("organization_id", organizationId),
      admin.schema("private").from("commerce_variants").select("id", { count: "exact", head: true }).eq("organization_id", organizationId),
      admin.schema("private").from("commerce_locations").select("id", { count: "exact", head: true }).eq("organization_id", organizationId),
      admin.schema("private").from("commerce_inventory_levels").select("id", { count: "exact", head: true }).eq("organization_id", organizationId),
    ]);
    if (connections.error || jobs.error || products.error || variants.error || locations.error || inventory.error) {
      return reply({ error: "Could not load commerce operations and inventory counts." }, 500);
    }
    return reply({
      ok: true,
      connections: connections.data || [],
      jobs: jobs.data || [],
      inventory_summary: {
        product_count: products.count || 0,
        variant_count: variants.count || 0,
        location_count: locations.count || 0,
        inventory_level_count: inventory.count || 0,
      },
      capabilities: {
        supported_inbound_jobs: ["catalog_import", "inventory_sync"],
        outbound_mutations_enabled: false,
        provider_adapters_deployed: false,
        note: "Only authorized provider connections can be queued. No marketplace accounts are connected unless shown above.",
      },
    });
  }

  if (action === "enqueue") {
    const connectionId = String(body?.connection_id || "").trim();
    const jobType = String(body?.job_type || "").trim().toLowerCase();
    const idempotencyKey = String(body?.idempotency_key || "").trim();
    const payload = body?.payload ?? {};
    if (!uuid.test(connectionId)) return reply({ error: "A valid provider connection ID is required." }, 400);
    if (!["catalog_import", "inventory_sync"].includes(jobType)) {
      return reply({ error: "Only inbound catalogue import and inventory sync can be queued." }, 400);
    }
    if (!/^[A-Za-z0-9._:-]{8,180}$/.test(idempotencyKey)) {
      return reply({ error: "Idempotency key must be 8–180 safe characters." }, 400);
    }
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) return reply({ error: "Payload must be a JSON object." }, 400);
    const serialized = JSON.stringify(payload);
    if (new TextEncoder().encode(serialized).length > 32000) return reply({ error: "Payload exceeds 32 KB." }, 413);

    const { data: connection, error: connectionError } = await admin.schema("private")
      .from("commerce_provider_connections")
      .select("id, organization_id, provider, connection_status")
      .eq("id", connectionId).eq("organization_id", organizationId).maybeSingle();
    if (connectionError) return reply({ error: "Could not verify provider connection." }, 500);
    if (!connection) return reply({ error: "Provider connection not found in this workspace." }, 404);
    if (connection.connection_status !== "authorized") {
      return reply({ error: "Provider connection must be authorized before a sync can be queued." }, 409);
    }

    const { data: job, error: enqueueError } = await admin.rpc("velora_commerce_enqueue_sync_job", {
      p_connection_id: connectionId,
      p_job_type: jobType,
      p_idempotency_key: idempotencyKey,
      p_job_payload: payload,
      p_priority: Math.min(Math.max(Number(body?.priority) || 100, 0), 1000),
      p_max_attempts: 5,
    });
    if (enqueueError) return reply({ error: "The sync job could not be queued.", detail: enqueueError.message }, 409);
    await admin.schema("private").from("commerce_integration_audit").insert({
      organization_id: organizationId,
      connection_id: connectionId,
      actor_user_id: userData.user.id,
      event_type: "sync_job_enqueued",
      outcome: "accepted",
      details: { job_type: jobType, idempotency_key: idempotencyKey },
    });
    return reply({
      ok: true,
      job,
      note: "Job queued. A provider adapter/worker must be deployed before any external data is fetched.",
    }, 202);
  }

  return reply({ error: "Unsupported action. Use overview or enqueue." }, 400);
});