import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const ORIGIN = "https://velora-intelligence-site.vercel.app";
const cors = {
  "Access-Control-Allow-Origin": "https://velora-intelligence-site.vercel.app",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const reply = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const clean = (v: unknown, max = 1000) => String(v ?? "").trim().slice(0, max);
const validUrl = (v: string) => { try { const u = new URL(v); return u.protocol === "https:"; } catch { return false; } };

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { error: "POST required" });
  const origin = req.headers.get("origin") || "";
  if (origin !== ORIGIN) return reply(403, { error: "Origin not allowed" });

  const url = Deno.env.get("SUPABASE_URL") || "";
  const anon = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || "";
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || "";
  if (!url || !anon || !service) return reply(503, { error: "Revenue engine credentials are not configured." });

  const auth = req.headers.get("Authorization") || "";
  if (!auth.startsWith("Bearer ")) return reply(401, { error: "Sign-in required." });
  const token = auth.slice(7);
  const userClient = createClient(url, anon, { global: { headers: { Authorization: auth } }, auth: { persistSession: false, autoRefreshToken: false } });
  const { data: userData, error: userError } = await userClient.auth.getUser(token);
  const actor = userData?.user;
  if (userError || !actor) return reply(401, { error: "A valid signed-in user is required." });

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return reply(400, { error: "Valid JSON required." }); }
  const organizationId = clean(body.organization_id, 36);
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(organizationId)) {
    return reply(400, { error: "A valid workspace ID is required." });
  }

  const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: org, error: orgError } = await admin.from("organizations").select("id,owner_id").eq("id", organizationId).maybeSingle();
  if (orgError || !org || org.owner_id !== actor.id) return reply(403, { error: "Workspace ownership verification failed." });

  const action = clean(body.action, 40);

  if (action === "dashboard") {
    const [partners, prospects, deals, receipts] = await Promise.all([
      admin.from("global_sales_prospects").select("id,company_name,website,source_url,verification_status,lead_status,notes,created_at").eq("organization_id", organizationId).eq("prospect_type", "partner").order("created_at", { ascending: false }).limit(100),
      admin.from("global_sales_prospects").select("id", { count: "exact", head: true }).eq("organization_id", organizationId),
      admin.from("commercial_deals").select("id", { count: "exact", head: true }).eq("organization_id", organizationId),
      userClient.rpc("velora_list_verified_revenue_receipts", { p_organization_id: organizationId }),
    ]);
    if (partners.error || prospects.error || deals.error || receipts.error) return reply(500, { error: "Could not load revenue dashboard.", detail: [partners.error, prospects.error, deals.error, receipts.error].find(Boolean)?.message });
    return reply(200, {
      ok: true,
      partner_programmes: partners.data || [],
      totals: { partner_programmes: partners.data?.length || 0, prospects: prospects.count || 0, deals: deals.count || 0, verified_receipts: Array.isArray(receipts.data) ? receipts.data.length : 0 },
      verified_receipts: Array.isArray(receipts.data) ? receipts.data : [],
      accounting_rule: "Only ledger receipts with verified status, payment reference and evidence are counted as collected revenue. Forecasts and agreements are not cash received.",
    });
  }

  if (action === "create_prospect") {
    const company = clean(body.company_name, 180);
    const sourceUrl = clean(body.source_url, 1000);
    const website = clean(body.website, 500);
    const type = clean(body.prospect_type, 30);
    const allowedTypes = ["partner", "buyer", "seller", "company", "service_client", "investor", "agent", "other"];
    const contactBasis = clean(body.contact_basis || "not_recorded", 40);
    const allowedBasis = ["not_recorded", "consent", "existing_relationship", "legitimate_interest_reviewed", "public_business_contact", "referral_permission", "other"];
    if (!company || !allowedTypes.includes(type) || !validUrl(sourceUrl) || (website && !validUrl(website)) || !allowedBasis.includes(contactBasis)) {
      return reply(400, { error: "Provide a company name, supported prospect type, HTTPS source URL, valid optional website, and supported contact basis." });
    }
    const { data, error } = await admin.from("global_sales_prospects").insert({
      organization_id: organizationId, created_by: actor.id, prospect_type: type,
      company_name: company, website: website || null, country: clean(body.country, 100) || null,
      industry: clean(body.industry, 120) || null, target_category: clean(body.target_category, 120) || null,
      source_type: type === "partner" ? "referral" : "website", source_url: sourceUrl,
      contact_basis: contactBasis, verification_status: "in_review", lead_status: "researching",
      currency_code: clean(body.currency_code || "USD", 3).toUpperCase(),
      next_action: "Verify the current programme or buyer need and confirm eligibility before contact or referral submission.",
      notes: clean(body.notes, 4000) || null,
    }).select("id,company_name,prospect_type,verification_status,lead_status,source_url").single();
    if (error) return reply(400, { error: "Prospect was not saved.", detail: error.message });
    return reply(201, { ok: true, prospect: data, external_contact_sent: false });
  }

  if (action === "update_prospect") {
    const id = clean(body.prospect_id, 50);
    const status = clean(body.lead_status, 40);
    const allowed = ["new", "researching", "qualified", "approved_to_contact", "contacted", "replied", "meeting", "negotiating", "won", "lost", "do_not_contact"];
    if (!/^[0-9a-f-]{36}$/i.test(id) || !allowed.includes(status)) return reply(400, { error: "Valid prospect ID and supported lead status required." });
    const { data: current, error: readError } = await admin.from("global_sales_prospects").select("id,contact_basis,notes").eq("id", id).eq("organization_id", organizationId).maybeSingle();
    if (readError || !current) return reply(404, { error: "Prospect not found." });
    if (status === "approved_to_contact" && !["consent", "existing_relationship", "legitimate_interest_reviewed", "public_business_contact", "referral_permission"].includes(current.contact_basis)) {
      return reply(409, { error: "A documented lawful contact basis is required before approving outreach." });
    }
    if (status === "won" && (!validUrl(clean(body.evidence_url, 1000)) || !clean(body.external_reference, 180))) {
      return reply(409, { error: "A referral or buyer win requires an HTTPS acceptance/attribution evidence URL and external reference." });
    }
    const notes = [current.notes, clean(body.notes, 1500), status === "won" ? "Acceptance evidence: " + clean(body.evidence_url, 1000) + "; external reference: " + clean(body.external_reference, 180) : ""].filter(Boolean).join("\n");
    const { data, error } = await admin.from("global_sales_prospects").update({ lead_status: status, notes, updated_at: new Date().toISOString() }).eq("id", id).eq("organization_id", organizationId).select("id,company_name,lead_status,contact_basis").single();
    if (error) return reply(400, { error: "Prospect status was not updated.", detail: error.message });
    return reply(200, { ok: true, prospect: data, external_contact_sent: false });
  }

  if (action === "record_revenue") {
    const type = clean(body.entry_type, 40);
    const amount = Number(body.amount);
    const currency = clean(body.currency_code, 3).toUpperCase();
    const title = clean(body.title, 180);
    const paymentRef = clean(body.payment_reference, 180);
    const evidenceUrl = clean(body.evidence_url, 1000);
    // Receipts are reserved for independently verified payment-provider flows.
    // This owner-facing endpoint may record forecasts, agreements and invoices only.
    const allowedTypes = ["expected_commission", "commission_agreement", "invoice"];
    if (!allowedTypes.includes(type) || !Number.isFinite(amount) || amount <= 0 || !/^[A-Z]{3}$/.test(currency) || title.length < 2) {
      return reply(400, { error: "Valid revenue type, positive amount, ISO currency and title are required." });
    }
    if (paymentRef || evidenceUrl) return reply(409, { error: "Payment references and receipt evidence can only be recorded by the verified payment reconciliation flow." });
    const commissionRate = body.commission_rate == null ? null : Number(body.commission_rate);
    if (commissionRate !== null && (!Number.isFinite(commissionRate) || commissionRate < 0 || commissionRate > 100)) {
      return reply(400, { error: "Commission rate must be a finite percentage between 0 and 100." });
    }
    const eventDate = clean(body.event_date, 10);
    const dueDate = clean(body.due_date, 10);
    const validDate = (value: string) => { if (!value) return true; if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false; const parsed = new Date(value + "T00:00:00.000Z"); return Number.isFinite(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value; };
    if (!validDate(eventDate) || !validDate(dueDate)) return reply(400, { error: "Event and due dates must be valid YYYY-MM-DD dates." });
    const { data, error } = await userClient.rpc("velora_record_manual_revenue", {
      p_organization_id: organizationId,
      p_entry_type: type,
      p_title: title,
      p_amount: amount,
      p_currency_code: currency,
      p_counterparty_name: clean(body.counterparty_name, 180) || null,
      p_commission_rate: commissionRate,
      p_event_date: eventDate || null,
      p_due_date: dueDate || null,
      p_invoice_reference: clean(body.invoice_reference, 180) || null,
      p_notes: clean(body.notes, 2000) || null,
    });
    if (error) return reply(400, { error: "Revenue event was not saved.", detail: error.message });
    return reply(201, { ok: true, revenue_event: data, counted_as_collected: false });
  }

  return reply(400, { error: "Unsupported action. Use dashboard, create_prospect, update_prospect or record_revenue." });
});