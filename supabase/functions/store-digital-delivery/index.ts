import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";

const PROJECT_URL = Deno.env.get("SUPABASE_URL") || "";
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || "";
const BUCKET = "velora-digital-products";
Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") || "";
  const cors = veloraCorsHeaders(origin, "POST, OPTIONS");
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return json({ error: "Origin not allowed" }, 403);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);
  if ((req.headers.get("origin") || "") !== "https://odorhenry002.github.io") {
    return json({ error: "Origin not allowed." }, 403);
  }
  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ") || !PROJECT_URL || !ANON_KEY || !SERVICE_KEY) {
    return json({ error: "Sign in or function configuration unavailable." }, 401);
  }

  try {
    const userClient = createClient(PROJECT_URL, ANON_KEY, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false }
    });
    const { data: { user }, error: userError } = await userClient.auth.getUser();
    if (userError || !user) return json({ error: "Your session is invalid. Sign in again." }, 401);

    const admin = createClient(PROJECT_URL, SERVICE_KEY, { auth: { persistSession: false } });
    const body = await req.json().catch(() => ({}));
    const action = body?.action === "provision" ? "provision" : "list";

    if (action === "provision") {
      const { data: members, error: memberError } = await admin
        .from("organization_members").select("organization_id,role")
        .eq("user_id", user.id).eq("role", "owner");
      if (memberError) throw memberError;
      const orgIds = (members || []).map((m: any) => m.organization_id);
      if (!orgIds.length) return json({ error: "Velora owner access required." }, 403);
      const { data: orgs, error: orgError } = await admin.from("organizations")
        .select("id,name").in("id", orgIds).eq("name", "VELORA INTELLIGENCE");
      if (orgError) throw orgError;
      if (!orgs?.length) return json({ error: "Velora workspace owner access required." }, 403);

      const uploaded: string[] = [];
      for (const [slug, names] of Object.entries(GROUPS)) {
        for (const name of names) {
          const asset = ASSETS.find((a: any) => a.path.endsWith("/" + name));
          if (!asset) throw new Error("Bundled product asset missing: " + name);
          const contentType = name.endsWith(".csv") ? "text/csv" : "text/markdown";
          const path = slug + "/" + name;
          const { error } = await admin.storage.from(BUCKET).upload(
            path, new Blob([asset.content], { type: contentType }),
            { contentType, upsert: true, cacheControl: "0" }
          );
          if (error) throw new Error("Private upload failed for " + name + ": " + error.message);
          uploaded.push(path);
        }
      }
      return json({
        success: true,
        uploaded_count: uploaded.length,
        products_provisioned: Object.keys(GROUPS),
        note: "Files are in a private bucket. Digital products remain unpublished until the owner approves their prices and product listings."
      });
    }

    const { data: orders, error: orderError } = await admin.from("store_orders")
      .select("id,product_id,paid_at,created_at,store_products!inner(slug,name,product_type)")
      .eq("user_id", user.id).eq("status", "paid")
      .eq("store_products.product_type", "digital")
      .order("paid_at", { ascending: false });
    if (orderError) throw orderError;

    const downloads: any[] = [];
    for (const order of (orders || [])) {
      const product = Array.isArray(order.store_products) ? order.store_products[0] : order.store_products;
      const slug = String(product?.slug || "");
      if (!/^[a-z0-9-]+$/.test(slug)) continue;
      const { data: files, error: listError } = await admin.storage.from(BUCKET)
        .list(slug, { limit: 100, sortBy: { column: "name", order: "asc" } });
      if (listError) throw listError;
      const links: any[] = [];
      for (const file of (files || [])) {
        if (!file.name || file.name.startsWith(".")) continue;
        const { data, error } = await admin.storage.from(BUCKET)
          .createSignedUrl(slug + "/" + file.name, 600, { download: file.name });
        if (error) throw error;
        links.push({ name: file.name, url: data.signedUrl, expires_in_seconds: 600 });
      }
      downloads.push({
        order_id: order.id,
        product_name: product?.name || "Velora digital product",
        paid_at: order.paid_at,
        files: links
      });
    }
    return json({
      downloads,
      note: "Only digital orders marked paid after server-side Paystack verification are eligible. Links expire after 10 minutes."
    });
  } catch (error) {
    console.error("Velora digital delivery error:", error);
    return json({ error: error instanceof Error ? error.message : "Digital delivery failed." }, 500);
  }
});