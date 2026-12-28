import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { PDFDocument } from "npm:pdf-lib@1.17.1";
import fontkit from "npm:@pdf-lib/fontkit@1.1.1";
import { extractApplicationMessage } from "./core.mjs";

const allowedOrigins = new Set([
  "https://odorhenry002.github.io",
  "https://velora-intelligence-site.netlify.app"
]);
const cors = (origin: string) => ({
  "Access-Control-Allow-Origin": allowedOrigins.has(origin) ? origin : "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
  "Vary": "Origin"
});
const reply = (body: unknown, status = 200, origin = "") =>
  new Response(JSON.stringify(body), { status, headers: cors(origin) });
const env = (key: string) => Deno.env.get(key) || "";
const FONT_URL = "https://raw.githubusercontent.com/google/fonts/main/ofl/notosans/NotoSans%5Bwdth%2Cwght%5D.ttf";
let fontPromise: Promise<Uint8Array> | null = null;

async function loadFont(): Promise<Uint8Array> {
  if (!fontPromise) fontPromise = (async () => {
    const response = await fetch(FONT_URL, { signal: AbortSignal.timeout(12000) });
    if (!response.ok) throw new Error("Unicode font download failed.");
    const bytes = new Uint8Array(await response.arrayBuffer());
    if (bytes.length < 100000 || bytes.length > 5000000) throw new Error("Unicode font validation failed.");
    return bytes;
  })().catch(error => { fontPromise = null; throw error; });
  return await fontPromise;
}
function cleanLine(value: string): string {
  return value.replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
    .replace(/\*\*(.*?)\*\*/g, "$1").replace(/__(.*?)__/g, "$1")
    .replace(/\*(.*?)\*/g, "$1").replace(/_(.*?)_/g, "$1")
    .replace(/<[^>]*>/g, "").trim();
}
async function makePdf(markdown: string): Promise<Uint8Array> {
  const pdf = await PDFDocument.create();
  pdf.registerFontkit(fontkit);
  const font = await pdf.embedFont(await loadFont(), { subset: true });
  const size: [number, number] = [595.28, 841.89], margin = 52, lineHeight = 14;
  let page = pdf.addPage(size), y = size[1] - margin;
  const ensure = (height: number) => { if (y - height < margin) { page = pdf.addPage(size); y = size[1] - margin; } };
  const draw = (value: string, fontSize: number, indent = 0) => {
    let line = "";
    for (const word of value.split(/\s+/).filter(Boolean)) {
      const next = line ? line + " " + word : word;
      if (line && font.widthOfTextAtSize(next, fontSize) > size[0] - margin * 2 - indent) {
        ensure(lineHeight); page.drawText(line, { x: margin + indent, y, size: fontSize, font }); y -= lineHeight; line = word;
      } else line = next;
    }
    if (line) { ensure(lineHeight); page.drawText(line, { x: margin + indent, y, size: fontSize, font }); y -= lineHeight; }
  };
  for (const raw of markdown.replace(/\r/g, "").split("\n")) {
    const line = raw.trim();
    if (!line) { y -= 5; continue; }
    const heading = line.match(/^#{1,3}\s+(.+)$/);
    if (heading) { y -= 4; ensure(22); draw(cleanLine(heading[1]), 12.5); y -= 2; continue; }
    const bullet = line.match(/^[-*•]\s+(.+)$/);
    if (bullet) { draw("• " + cleanLine(bullet[1]), 10.2, 8); continue; }
    if (/^[-*_]{3,}$/.test(line)) { y -= 5; continue; }
    draw(cleanLine(line), 10.2);
  }
  const bytes = new Uint8Array(await pdf.save());
  if (bytes.length < 1000 || bytes.length > 4 * 1024 * 1024 || String.fromCharCode(...bytes.slice(0, 5)) !== "%PDF-") {
    throw new Error("Generated tailored CV PDF failed validation.");
  }
  return bytes;
}
function toBase64(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, Math.min(i + 0x8000, bytes.length)));
  return btoa(binary);
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("Origin") || "";
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(origin) });
  if (req.method !== "POST") return reply({ error: "POST required" }, 405, origin);
  if (origin && !allowedOrigins.has(origin)) return reply({ error: "Origin not allowed" }, 403, origin);

  const url = env("SUPABASE_URL");
  const key = env("SUPABASE_ANON_KEY") || env("SUPABASE_PUBLISHABLE_KEY");
  const authorization = req.headers.get("Authorization") || "";
  if (!url || !key) return reply({ error: "Application package service is not configured." }, 503, origin);
  if (!authorization.startsWith("Bearer ")) return reply({ error: "Sign in is required." }, 401, origin);

  const db = createClient(url, key, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false }
  });
  const { data: authData, error: authError } = await db.auth.getUser();
  if (authError || !authData.user) return reply({ error: "Your session is invalid. Sign in again." }, 401, origin);
  let body: { organization_id?: string; application_id?: string };
  try { body = await req.json(); } catch { return reply({ error: "Valid JSON is required." }, 400, origin); }
  const organizationId = String(body.organization_id || "");
  const applicationId = String(body.application_id || "");
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  if (!uuid.test(organizationId) || !uuid.test(applicationId)) return reply({ error: "Valid workspace and application IDs are required." }, 400, origin);

  const { data: app, error: appError } = await db.from("job_applications")
    .select("id,organization_id,created_by,role_title,organisation,country,source_url,verified_submission_url,submission_route_verified,portal_provider,portal_adapter_version,adapter_verified,supporting_document_ids,status,cv_document_id,tailored_cv_draft,cover_letter_draft,application_draft")
    .eq("id", applicationId).eq("organization_id", organizationId).maybeSingle();
  if (appError || !app) return reply({ error: "Application not found or access denied." }, 404, origin);
  if (app.created_by !== authData.user.id) return reply({ error: "Only the application owner can export this package." }, 403, origin);
  if (app.status !== "Ready for review") return reply({ error: "The application must be fully prepared and ready for review." }, 409, origin);
  if (!app.cv_document_id || !app.tailored_cv_draft || String(app.tailored_cv_draft).trim().length < 250 ||
      !app.cover_letter_draft || String(app.cover_letter_draft).trim().length < 150 ||
      !app.application_draft || String(app.application_draft).trim().length < 250) {
    return reply({ error: "The linked CV, tailored CV, cover letter and application answers must all be complete." }, 409, origin);
  }
  // Never export a CV or supporting documents to an opportunity/source URL.
  // Only a trusted, explicitly verified application route may receive a package.
  if (app.submission_route_verified !== true || !String(app.verified_submission_url || "").trim()) {
    return reply({ error: "A trusted verified official application route is required before exporting personal application documents." }, 409, origin);
  }

  // Re-check append-only route, adapter and provider-permission evidence immediately
  // before releasing private documents. A revocation after queue claim must stop release.
  const { data: providerEvidenceActive, error: providerEvidenceError } = await db.rpc("velora_check_provider_attestations", {
    p_subject_type: "job_application",
    p_subject_id: app.id,
    p_organization_id: app.organization_id,
    p_owner_id: app.created_by,
    p_provider_key: app.portal_provider,
    p_exact_url: app.verified_submission_url,
    p_require_permission: true
  });
  if (providerEvidenceError || providerEvidenceActive !== true) {
    return reply({ error: "Private document release is blocked: current append-only provider attestations are missing, expired, mismatched or revoked." }, 409, origin);
  }
  let target: URL;
  try { target = new URL(String(app.verified_submission_url)); } catch { return reply({ error: "The verified official application URL is missing or invalid." }, 422, origin); }
  if (target.protocol !== "https:" || target.username || target.password) return reply({ error: "Only credential-free HTTPS verified application URLs are accepted." }, 422, origin);

  const { data: doc, error: docError } = await db.from("application_documents")
    .select("id,user_id,document_type,title,storage_path,mime_type,file_size_bytes")
    .eq("id", app.cv_document_id).eq("user_id", authData.user.id).maybeSingle();
  if (docError || !doc || doc.document_type !== "cv" || !String(doc.storage_path || "").startsWith(authData.user.id + "/")) {
    return reply({ error: "The linked source CV is not available in your private vault." }, 403, origin);
  }

  const { data: handoffs } = await db.from("velora_application_portal_handoffs")
    .select("id").eq("application_id", app.id).eq("organization_id", organizationId).eq("initiated_by", authData.user.id);
  const handoffIds = (handoffs || []).map((h:any) => h.id);
  let screeningAnswers: Array<{fieldKey:string;prompt:string;fieldType:string;answer:string;options:unknown[];evidenceRefs:unknown[];answerStatus:string}> = [];
  if (handoffIds.length) {
    const { data: questionRows } = await db.from("velora_application_portal_questions")
      .select("field_key,prompt,field_type,draft_answer,options,evidence_refs,answer_status")
      .in("handoff_id", handoffIds).eq("organization_id", organizationId).eq("answer_status", "user_confirmed");
    screeningAnswers = (questionRows || [])
      .filter((q:any) => String(q.draft_answer || "").trim() && Array.isArray(q.evidence_refs) && q.evidence_refs.length > 0)
      .slice(0,40)
      .map((q:any) => ({fieldKey:q.field_key,prompt:q.prompt,fieldType:q.field_type,answer:q.draft_answer,options:q.options||[],evidenceRefs:q.evidence_refs,answerStatus:q.answer_status}));
  }

  const { data: profile } = await db.from("application_profiles")
    .select("full_name,email,phone,location")
    .eq("user_id", authData.user.id).maybeSingle();

  const supportingDocuments: Array<{documentType:string;title:string;fileName:string;mimeType:string;base64:string}> = [];
  const supportIds = Array.isArray(app.supporting_document_ids) ? app.supporting_document_ids.slice(0,4) : [];
  let supportTotalBytes = 0;
  if (supportIds.length) {
    const { data: supportRows, error: supportError } = await db.from("application_documents")
      .select("id,user_id,document_type,title,storage_path,mime_type,file_size_bytes")
      .in("id", supportIds).eq("user_id", authData.user.id);
    if (supportError || !supportRows || supportRows.length !== supportIds.length ||
        supportRows.some((d:any) => !String(d.storage_path || "").startsWith(authData.user.id + "/") || d.document_type === "cv")) {
      return reply({ error: "One or more supporting documents are unavailable or not owned by this account." }, 403, origin);
    }
    for (const d of supportRows) {
      if (Number(d.file_size_bytes || 0) > 3 * 1024 * 1024) return reply({ error: "A supporting document exceeds the 3 MB browser-attachment limit." }, 413, origin);
      const { data: blob, error: downloadError } = await db.storage.from("velora-private-applications").download(d.storage_path);
      if (downloadError || !blob) return reply({ error: "Could not read a linked supporting document from the private vault." }, 500, origin);
      const bytes = new Uint8Array(await blob.arrayBuffer());
      supportTotalBytes += bytes.length;
      if (supportTotalBytes > 2 * 1024 * 1024) return reply({ error: "Linked supporting documents exceed the combined 2 MB browser-attachment limit." }, 413, origin);
      supportingDocuments.push({
        documentType: String(d.document_type || "supporting"),
        title: String(d.title || "Supporting document"),
        fileName: String(d.storage_path).split("/").pop() || "supporting-document",
        mimeType: String(d.mime_type || blob.type || "application/octet-stream"),
        base64: toBase64(bytes)
      });
    }
  }

  try {
    const pdf = await makePdf(String(app.tailored_cv_draft));
    const role = String(app.role_title || "Application").replace(/[^a-z0-9._ -]/gi, " ").trim().replace(/\s+/g, "_").slice(0, 70) || "Application";
    // Last possible recheck after private files and the PDF are prepared, immediately
    // before returning any document bytes to the browser worker.
    const {data:releaseStillAuthorized,error:releaseCheckError}=await db.rpc("velora_check_provider_attestations",{
      p_subject_type:"job_application",p_subject_id:app.id,p_organization_id:app.organization_id,
      p_owner_id:app.created_by,p_provider_key:app.portal_provider,p_exact_url:app.verified_submission_url,
      p_require_permission:true
    });
    if(releaseCheckError||releaseStillAuthorized!==true){
      return reply({error:"Private document release was cancelled because provider attestations changed during package preparation."},409,origin);
    }
    return reply({
      applicationId: app.id,
      sourceUrl: target.toString(),
      targetHost: target.hostname,
      roleTitle: app.role_title,
      organisation: app.organisation,
      fullName: profile?.full_name || authData.user.user_metadata?.full_name || "",
      email: profile?.email || authData.user.email || "",
      phone: profile?.phone || "",
      location: profile?.location || "",
      coverLetter: app.cover_letter_draft,
      applicationText: extractApplicationMessage(String(app.application_draft || "")),
      cvFileName: role + "_Tailored_CV.pdf",
      cvMimeType: "application/pdf",
      cvBase64: toBase64(pdf),
      supportingDocuments,
      screeningAnswers,
      portalProvider: app.portal_provider || "generic",
      portalAdapterVersion: app.portal_adapter_version || "",
      adapterVerified: app.adapter_verified === true,
      autoSubmitAllowed: false,
      routeMode: "fill_and_review",
      note: "Prepared content and tailored CV only. This package has not been submitted."
    }, 200, origin);
  } catch (error) {
    return reply({ error: (error as Error).message || "Could not generate the tailored CV file." }, 500, origin);
  }
});