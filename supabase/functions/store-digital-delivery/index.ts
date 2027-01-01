import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";

const PROJECT_URL = Deno.env.get("SUPABASE_URL") || "";
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || "";
const BUCKET = "velora-digital-products";
const ASSETS = [{"path":"digital-products/procurement-supplier-sourcing-playbook.md","content":"# Velora Procurement & Supplier Sourcing Playbook\n\n**Version:** 1.0  \n**Format:** Practical digital guide  \n**Purpose:** Help a buyer structure a repeatable, auditable supplier-sourcing process.\n\n## 1. Define the requirement before searching\nWrite a clear specification before contacting suppliers:\n- Item/service description, model or technical standard.\n- Quantity, unit of measure, acceptable alternatives and quality requirements.\n- Delivery destination, required date and delivery terms.\n- Required certificates, licences, insurance and after-sales support.\n- Budget range and currency, if approved for disclosure.\n- Evaluation criteria and who has authority to approve the purchase.\n\nDo not publish confidential budgets, customer data or sensitive technical details without authorization.\n\n## 2. Build a longlist\nUse official manufacturer directories, recognized trade associations, public procurement portals, referrals and supplier websites. Record the original source URL and the date checked. Do not treat a directory listing as proof that a company is genuine or capable.\n\n## 3. Verify each supplier\nRequest and independently check, as appropriate:\n- Legal business name, registration number and registered address.\n- Tax and sector-specific licences where relevant.\n- Manufacturer, distributor or agent status and authorization letter.\n- Product datasheets, standards, certificates and warranty terms.\n- Relevant project references and permission to contact referees.\n- Bank-account beneficiary name against the contracting legal entity.\n- Export/import capability, country restrictions and delivery history.\n\nA document supplied by a vendor is evidence to review, not independent verification. Never describe a supplier as verified until the checks are completed and recorded.\n\n## 4. Issue a comparable RFQ\nSend the same specification, quantity, delivery location, deadline and response format to each shortlisted supplier. Ask for:\n- Unit price and total price, currency and validity period.\n- Taxes, duties, freight, insurance and other exclusions.\n- Lead time, delivery schedule and Incoterms where relevant.\n- Technical deviations and proposed alternatives.\n- Payment milestones, warranty, returns and support.\n- Quote contact and authorized signatory.\n\n## 5. Evaluate offers consistently\nFirst assess mandatory compliance. Then compare total landed cost, technical fit, delivery risk, warranty, supplier evidence and payment terms. Record the reason for any disqualification or exception. Do not select solely on the lowest headline price.\n\n## 6. Negotiate and approve\nKeep a written negotiation log. Confirm the final specification, scope, price, currency, tax treatment, delivery terms, acceptance criteria and remedies. Obtain approval from the authorized buyer before issuing a purchase order or signing a contract.\n\n## 7. Control the transaction\nUse a written purchase order or contract. Verify any bank-detail change by calling a previously verified number. Do not pay a new beneficiary solely because an email requests it. Record shipment documents, inspection, proof of delivery, invoice matching and acceptance.\n\n## 8. Red flags\nPause and investigate if there are pressure tactics, unverifiable registration details, mismatched bank beneficiaries, copied certificates, implausible prices, requests for personal-account payment, unexplained advance fees or refusal to provide a written quote.\n\n## 9. Suggested sourcing file\nKeep the requirement, source log, supplier evidence, RFQ, quotes, comparison, due-diligence notes, approvals, purchase order, delivery evidence and invoice reconciliation together.\n\n## Important limitations\nThis guide is an operational template, not legal, tax, engineering or investment advice. Requirements vary by country, product and industry. Use qualified professionals for regulated, safety-critical or high-value purchases.\n"},{"path":"digital-products/supplier-rfq-comparison-workbook.csv","content":"Supplier,Country,Website,Source URL,Date Checked,Legal Name Verified,Registration Reference,Manufacturer or Distributor,Authorization Evidence,Technical Compliance,Certificate Evidence,Reference Checks,Quoted Item,Quantity,Unit,Unit Price,Currency,Taxes,Freight,Insurance,Other Costs,Total Landed Cost,Lead Time,Quote Valid Until,Payment Terms,Warranty,Delivery Terms,Exceptions or Risks,Due Diligence Status,Evaluation Score,Decision,Reviewer,Next Action\n,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,"},{"path":"digital-products/opportunity-tender-tracker-guide.md","content":"# Velora Tender & Opportunity Tracker Guide\n\n**Version:** 1.0  \n**Purpose:** Track opportunities from discovery to a documented go/no-go decision and final outcome.\n\n## 1. Capture the source\nFor every record, save the original notice URL, issuing organization, country, publication date, deadline, date last checked and the source language. Preserve the original title. A search snippet is not enough to prove that an opportunity is open.\n\n## 2. Classify the opportunity\nUse a consistent type such as public tender, private RFQ, grant, investment, job, freelance contract, buyer request, supplier offer, distribution/agency, partnership, acquisition or asset sale. Keep the opportunity class separate from its current status.\n\n## 3. Verify that it is real and current\nOpen the original source. Check whether the notice is active, amended, cancelled, awarded or expired. Confirm the contracting authority or publisher, reference number, submission route and any official clarification notices. Mark unconfirmed records as unverified.\n\n## 4. Extract requirements\nRecord geography, eligible entity types, registration, experience, turnover, licences, certifications, local-content rules, language, delivery location, mandatory documents, budget/value only where published, deadline and time zone. Do not infer eligibility from a headline.\n\n## 5. Decide whether to proceed\nUse a documented go/no-go review:\n- Is the opportunity still open?\n- Can the applicant legally participate?\n- Are mandatory qualifications genuinely met?\n- Is there enough time to prepare a compliant response?\n- Can delivery be performed with available capacity and partners?\n- Is the funding, working capital or bid security requirement understood?\n- Are the commercial terms and risks acceptable?\n\nDo not submit a bid or application without approval from the authorized applicant.\n\n## 6. Build a compliant response\nCreate a requirements matrix. Assign each requirement an owner, evidence file, status and reviewer. Use only accurate experience, references, certifications and financial information. Mark gaps honestly. Never fabricate a CV, past performance, bank statement, certificate or partner commitment.\n\n## 7. Manage the deadline\nRecord the deadline exactly as published, including time zone. Set internal milestones for questions, partner inputs, document review, approval and submission. Check the source again before submission because deadlines and addenda can change.\n\n## 8. Record the outcome\nTrack submitted, shortlisted, awarded, unsuccessful, withdrawn, cancelled or expired. Store evidence of submission and the official result. Separate pipeline value from awarded value, invoiced revenue and cash collected.\n\n## 9. Fraud and fee warnings\nUse official portals and independently verified contacts. Treat requests for personal-account payments, guaranteed-award fees, unexplained agent charges or unofficial document channels as red flags. Confirm any mandatory fee directly in the official notice.\n\n## 10. Recommended record fields\nOpportunity ID, title, type, issuer, country, source URL, source language, reference number, published date, last checked, deadline/time zone, status, eligibility, mandatory documents, value/currency, estimated effort, bid cost, owner, go/no-go reason, next action, submission evidence and outcome.\n\n## Important limitations\nThis is a tracking and preparation guide, not a guarantee of eligibility or award. Procurement, grant, employment and investment rules differ by jurisdiction. Obtain specialist advice for legal, tax, financial and regulated matters.\n"},{"path":"digital-products/opportunity-tender-pipeline.csv","content":"Opportunity ID,Title,Opportunity Type,Issuer,Country,Source URL,Original Language,Reference Number,Published Date,Last Checked,Deadline,Deadline Time Zone,Current Status,Eligibility Summary,Mandatory Registration,Experience Requirement,Licences or Certificates,Required Documents,Published Value,Value Currency,Estimated Preparation Cost,Working Capital or Bid Security,Go No-Go,Reason,Owner,Next Action,Internal Review Date,Submission Date,Submission Evidence URL,Outcome,Outcome Evidence URL,Pipeline Value,Revenue Collected\n,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,"},{"path":"digital-products/freelance-client-delivery-playbook.md","content":"# Velora Freelance Client Delivery Playbook\n\n**Version:** 1.0  \n**Purpose:** Help independent professionals scope, price, deliver and close client work professionally.\n\n## 1. Qualify the enquiry\nConfirm the client's identity and business context, the problem to solve, intended audience, expected output, deadline, budget range, decision-maker and preferred communication channel. Do not begin substantial unpaid work or share sensitive information before basic checks.\n\n## 2. Define a deliverable\nTranslate the request into specific outputs. State file formats, quantity, length or coverage, source requirements, revision rounds, dependencies and acceptance criteria. Separate included work from exclusions.\n\n## 3. Price responsibly\nEstimate hours, research effort, software or data costs, revisions, taxes, payment fees and risk. Set a fixed fee only when scope is sufficiently clear. For uncertain work, propose a paid discovery stage or milestone pricing. Never promise outcomes outside your control.\n\n## 4. Send a written proposal\nInclude:\n- Client and provider details.\n- Problem statement and objectives.\n- Deliverables and exclusions.\n- Milestones and dates.\n- Price, currency, taxes and payment schedule.\n- Client responsibilities and required inputs.\n- Confidentiality, data handling and intellectual-property terms.\n- Revision, cancellation, refund and acceptance terms.\n- Proposal validity and approval method.\n\n## 5. Start only after authorization\nObtain written acceptance and any agreed deposit or purchase order. Confirm that funds have actually cleared before treating a payment as received. Do not rely on screenshots alone.\n\n## 6. Deliver with evidence\nMaintain a task log, versioned files, source references, quality checklist and milestone updates. Use only data the client is authorized to provide. Avoid uploading confidential client material to unapproved tools or services.\n\n## 7. Manage changes\nIf the client changes scope, explain the impact on price and timing. Obtain written approval for a change order before doing the extra work.\n\n## 8. Review and acceptance\nRun a quality check against the agreed specification. Deliver through the agreed channel, request written acceptance and record any defects or included revisions. Keep a copy of the final approved deliverables.\n\n## 9. Invoice and close\nIssue an accurate invoice where legally required. Reconcile payments, fees, refunds and outstanding balances. Ask permission before using client work as a public case study or testimonial.\n\n## 10. Build repeat business ethically\nAfter successful completion, ask whether the client wants ongoing support. Offer a clear retainer or recurring service with defined capacity, response times, deliverables and cancellation terms. Do not send unsolicited bulk messages or imply an existing relationship.\n\n## Important limitations\nThis playbook is general business guidance, not legal, tax or accounting advice. Contract, privacy, consumer, employment and tax rules vary by jurisdiction.\n"},{"path":"digital-products/freelance-client-project-pipeline.csv","content":"Client,Organization,Country,Contact Name,Contact Email,Lead Source,Source URL,Date Received,Problem Statement,Deliverables,Scope Exclusions,Deadline,Milestones,Quoted Fee,Fee Currency,Payment Schedule,Deposit Received,Payment Reference,Project Status,Client Inputs Needed,Data Sensitivity,Agreement Status,Quality Review,Delivery URL,Delivered Date,Client Acceptance,Revision Count,Final Invoice,Amount Collected,Outstanding Balance,Next Action,Follow Up Date,Notes\n,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,"}];
const GROUPS: Record<string,string[]> = {
  "digital-templates": [
    "procurement-supplier-sourcing-playbook.md",
    "supplier-rfq-comparison-workbook.csv"
  ],
  "business-guides": [
    "opportunity-tender-tracker-guide.md",
    "opportunity-tender-pipeline.csv"
  ],
  "premium-digital-toolkit": [
    "procurement-supplier-sourcing-playbook.md",
    "supplier-rfq-comparison-workbook.csv",
    "opportunity-tender-tracker-guide.md",
    "opportunity-tender-pipeline.csv",
    "freelance-client-delivery-playbook.md",
    "freelance-client-project-pipeline.csv"
  ]
};

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") || "";
  const cors = veloraCorsHeaders(origin, "POST, OPTIONS");
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return json({ error: "Origin not allowed" }, 403);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);
  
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
      .select("id,product_id,paid_at,created_at,amount_kobo,currency_code,paystack_reference,store_products!inner(slug,name,product_type)")
      .eq("user_id", user.id).eq("status", "paid")
      .eq("store_products.product_type", "digital")
      .order("paid_at", { ascending: false });
    if (orderError) throw orderError;

    const downloads: any[] = [];
    let blockedOrders = 0;
    for (const order of (orders || [])) {
      const product = Array.isArray(order.store_products) ? order.store_products[0] : order.store_products;
      const slug = String(product?.slug || "");
      if (!/^[a-z0-9-]+$/.test(slug)) continue;

      // A paid flag alone is not sufficient for fulfilment. Require the exact
      // immutable, provider-signed receipt produced atomically by the DB verifier.
      const { data: receipt, error: receiptError } = await admin.from("global_revenue_ledger")
        .select("id,amount,currency_code,payment_reference,verified_by,evidence_notes")
        .eq("organization_id", "fe577b61-ce5a-4a47-9663-32cf9a19b2d7")
        .eq("store_order_id", order.id)
        .eq("entry_type", "receipt")
        .eq("status", "verified")
        .maybeSingle();
      if (receiptError) throw receiptError;
      let evidence: Record<string, unknown> = {};
      try {
        evidence = typeof receipt?.evidence_notes === "string"
          ? JSON.parse(receipt.evidence_notes)
          : (receipt?.evidence_notes && typeof receipt.evidence_notes === "object"
            ? receipt.evidence_notes as Record<string, unknown>
            : {});
      } catch { evidence = {}; }
      const receiptMatches = !!receipt &&
        receipt.verified_by === null &&
        receipt.payment_reference === order.paystack_reference &&
        receipt.currency_code === order.currency_code &&
        Number(receipt.amount) === Number(order.amount_kobo) / 100 &&
        evidence.provider === "Paystack" &&
        evidence.verification === "paystack_webhook_signature" &&
        evidence.paystack_domain === "live" &&
        typeof evidence.transaction_id === "string" &&
        /^[1-9][0-9]*$/.test(evidence.transaction_id);
      if (!receiptMatches) {
        blockedOrders++;
        continue;
      }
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
      blocked_orders: blockedOrders,
      note: "Only digital orders with an exact database-verified signed Paystack receipt are eligible. Links expire after 10 minutes."
    });
  } catch (error) {
    console.error("Velora digital delivery error:", error);
    return json({ error: error instanceof Error ? error.message : "Digital delivery failed." }, 500);
  }
});