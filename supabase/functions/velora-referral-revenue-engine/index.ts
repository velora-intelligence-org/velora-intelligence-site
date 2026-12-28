import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { isTrustedPaystackReceipt, manualReceiptStatus } from "../_shared/velora-revenue-evidence.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const OWNER_ID = "b07f388c-71a4-42d4-9656-71167f21a8fc";
const ORIGIN = "https://odorhenry002.github.io";
const cors = {
  "Access-Control-Allow-Origin": ORIGIN,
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
  if (req.headers.get("origin") !== ORIGIN) return reply(403, { error: "Origin not allowed" });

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
  if (userError || !actor || actor.id !== OWNER_ID) return reply(403, { error: "Only the verified Velora workspace owner can use this endpoint." });

  const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: org, error: orgError } = await admin.from("organizations").select("id,owner_id").eq("id", ORG_ID).maybeSingle();
  if (orgError || !org || org.owner_id !== actor.id) return reply(403, { error: "Workspace ownership verification failed." });

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return reply(400, { error: "Valid JSON required." }); }
  const action = clean(body.action, 40);

  if (action === "dashboard") {
    const [partners, prospects, deals, receipts] = await Promise.all([
      admin.from("global_sales_prospects").select("id,company_name,website,source_url,verification_status,lead_status,notes,created_at").eq("organization_id", ORG_ID).eq("prospect_type", "partner").order("created_at", { ascending: false }).limit(100),
      admin.from("global_sales_prospects").select("id", { count: "exact", head: true }).eq("organization_id", ORG_ID),
      admin.from("commercial_deals").select("id", { count: "exact", head: true }).eq("organization_id", ORG_ID),
      admin.from("global_revenue_ledger").select("id,amount,currency_code,payment_reference,evidence_url,verified_at,title,evidence_notes,store_order_id,verified_by").eq("organization_id", ORG_ID).eq("entry_type", "receipt").eq("status", "verified").not("store_order_id", "is", null).is("verified_by", null).like("evidence_notes", "%server_to_server_success%").order("verified_at", { ascending: false }).limit(100),
    ]);
    if (partners.error || prospects.error || deals.error || receipts.error) return reply(500, { error: "Could not load revenue dashboard.", detail: [partners.error, prospects.error, deals.error, receipts.error].find(Boolean)?.message });
    const trustedReceipts = (receipts.data || []).filter(isTrustedPaystackReceipt);
    return reply(200, {
      ok: true,
      partner_programmes: partners.data || [],
      totals: { partner_programmes: partners.data?.length || 0, prospects: prospects.count || 0, deals: deals.count || 0, verified_receipts: trustedReceipts.length },
      verified_receipts: trustedReceipts,
      accounting_rule: "Only verified receipts created by the server-side Paystack order verification path (linked store_order_id, null verified_by, and server_to_server_success evidence marker) are counted as collected revenue. Owner-entered references, URLs and receipt evidence remain reported, not verified.",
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
      organization_id: ORG_ID, created_by: actor.id, prospect_type: type,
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
    const { data: current, error: readError } = await admin.from("global_sales_prospects").select("id,contact_basis,notes").eq("id", id).eq("organization_id", ORG_ID).maybeSingle();
    if (readError || !current) return reply(404, { error: "Prospect not found." });
    if (status === "approved_to_contact" && !["consent", "existing_relationship", "legitimate_interest_reviewed", "public_business_contact", "referral_permission"].includes(current.contact_basis)) {
      return reply(409, { error: "A documented lawful contact basis is required before approving outreach." });
    }
    if (status === "won" && (!validUrl(clean(body.evidence_url, 1000)) || !clean(body.external_reference, 180))) {
      return reply(409, { error: "A referral or buyer win requires an HTTPS acceptance/attribution evidence URL and external reference." });
    }
    const notes = [current.notes, clean(body.notes, 1500), status === "won" ? "Acceptance evidence: " + clean(body.evidence_url, 1000) + "; external reference: " + clean(body.external_reference, 180) : ""].filter(Boolean).join("\n");
    const { data, error } = await admin.from("global_sales_prospects").update({ lead_status: status, notes, updated_at: new Date().toISOString() }).eq("id", id).eq("organization_id", ORG_ID).select("id,company_name,lead_status,contact_basis").single();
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
    const isReceipt = type === "receipt";
    const allowedTypes = ["expected_commission", "commission_agreement", "invoice", "receipt"];
    if (!allowedTypes.includes(type) || !Number.isFinite(amount) || amount <= 0 || !/^[A-Z]{3}$/.test(currency) || title.length < 2) {
      return reply(400, { error: "Valid revenue type, positive amount, ISO currency and title are required." });
    }
    if (isReceipt && (!paymentRef || !validUrl(evidenceUrl))) return reply(409, { error: "Collected revenue requires a payment reference and HTTPS payment evidence." });
    const status = isReceipt ? manualReceiptStatus() : type === "invoice" ? "issued" : type === "commission_agreement" ? "agreed" : "forecast";
    const { data, error } = await admin.from("global_revenue_ledger").insert({
      organization_id: ORG_ID, created_by: actor.id, entry_type: type, title,
      counterparty_name: clean(body.counterparty_name, 180) || null, amount, currency_code: currency,
      commission_rate: body.commission_rate == null ? null : Number(body.commission_rate),
      status, event_date: clean(body.event_date, 10) || new Date().toISOString().slice(0, 10),
      due_date: clean(body.due_date, 10) || null, invoice_reference: clean(body.invoice_reference, 180) || null,
      payment_reference: isReceipt ? paymentRef : null, evidence_url: isReceipt ? evidenceUrl : null,
      evidence_notes: clean(body.evidence_notes, 2000) || null, notes: clean(body.notes, 2000) || null,
      verified_at: null, verified_by: null,
    }).select("id,entry_type,title,amount,currency_code,status,payment_reference,evidence_url,verified_at").single();
    if (error) return reply(400, { error: "Revenue event was not saved.", detail: error.message });
    return reply(201, { ok: true, revenue_event: data, counted_as_collected: false, evidence_classification: isReceipt ? "reported_pending_independent_verification" : "not_a_receipt" });
  }

  return reply(400, { error: "Unsupported action. Use dashboard, create_prospect, update_prospect or record_revenue." });
});