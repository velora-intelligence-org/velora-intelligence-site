export type ProspectSafetyRow = {
  id?: string; organization_id?: string; email?: string | null;
  contact_basis?: string | null; verification_status?: string | null;
  lead_status?: string | null; source_url?: string | null;
};
export const normalizeRecipient = (value: unknown): string =>
  String(value ?? "").trim().toLowerCase();
export function isValidEvidenceUrl(value: unknown): boolean {
  const raw = String(value ?? "");
  const commonHttpsUrl = /^https:\/\/(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:[/?#][^\s]*)?$/i;
  if (!raw || raw !== raw.trim() || /\s/.test(raw) || !commonHttpsUrl.test(raw)) return false;
  try {
    const parsed = new URL(raw);
    return parsed.protocol === "https:" && !!parsed.hostname &&
      !parsed.username && !parsed.password && parsed.hostname.includes(".") &&
      parsed.port === "";
  } catch {
    return false;
  }
}
export function evaluateProspectSafety(
  row: ProspectSafetyRow | null,
  organizationId: string,
  prospectId: string,
  recipient: string
): { ok: boolean; reason?: string } {
  if (!row) return { ok: false, reason: "prospect_not_found" };
  if (row.id !== prospectId || row.organization_id !== organizationId)
    return { ok: false, reason: "prospect_scope_mismatch" };
  if (!normalizeRecipient(row.email) || normalizeRecipient(row.email) !== normalizeRecipient(recipient))
    return { ok: false, reason: "prospect_email_mismatch" };
  if (String(row.verification_status || "").toLowerCase() !== "verified")
    return { ok: false, reason: "prospect_not_verified" };
  if (String(row.contact_basis || "").toLowerCase() !== "public_business_contact")
    return { ok: false, reason: "contact_basis_not_approved_for_business_outreach" };
  if (String(row.lead_status || "").toLowerCase() === "do_not_contact")
    return { ok: false, reason: "prospect_do_not_contact" };
  if (String(row.lead_status || "").toLowerCase() !== "approved_to_contact")
    return { ok: false, reason: "prospect_not_approved_to_contact" };
  if (!isValidEvidenceUrl(row.source_url))
    return { ok: false, reason: "prospect_evidence_url_missing_or_invalid" };
  return { ok: true };
}
export async function checkOutboundRecipientSafety(
  db: any,
  input: { organizationId: string; recipient: string; businessOutreach: boolean; prospectId?: string | null }
): Promise<{ ok: boolean; reason?: string }> {
  const email = normalizeRecipient(input.recipient);
  if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))
    return { ok: false, reason: "recipient_invalid" };
  const now = new Date().toISOString();
  let suppression: any;
  try {
    const result = await db
      .from("velora_email_suppressions").select("id,reason,hold_until")
      .eq("organization_id", input.organizationId).eq("email_normalized", email)
      .eq("status", "active").or("hold_until.is.null,hold_until.gt." + now)
      .limit(1).maybeSingle();
    if (result.error) return { ok: false, reason: "suppression_lookup_failed" };
    suppression = result.data;
  } catch {
    return { ok: false, reason: "suppression_lookup_failed" };
  }
  if (suppression) return { ok: false, reason: "recipient_suppressed:" + String(suppression.reason || "active") };
  if (!input.businessOutreach) return { ok: true };
  if (!input.prospectId) return { ok: false, reason: "prospect_id_missing" };
  try {
    const result = await db
      .from("global_sales_prospects")
      .select("id,organization_id,email,contact_basis,verification_status,lead_status,source_url")
      .eq("id", input.prospectId).eq("organization_id", input.organizationId).maybeSingle();
    if (result.error) return { ok: false, reason: "prospect_lookup_failed" };
    return evaluateProspectSafety(result.data, input.organizationId, input.prospectId, email);
  } catch {
    return { ok: false, reason: "prospect_lookup_failed" };
  }
}

/** Run the provider callback only after the live recipient safety gate passes. */
export async function sendWithOutboundSafety<T>(
  db: any,
  input: { organizationId: string; recipient: string; businessOutreach: boolean; prospectId?: string | null },
  send: () => Promise<T>
): Promise<{ ok: true; value: T } | { ok: false; reason: string }> {
  const safety = await checkOutboundRecipientSafety(db, input);
  if (!safety.ok) return { ok: false, reason: safety.reason || "outbound_safety_blocked" };
  return { ok: true, value: await send() };
}


/** Shared conditional UPDATE primitive: only one worker can move an eligible action to sending. */
async function claimEmailAction(
  db: any,
  actionId: string,
  expectedStatus: "approved" | "queued",
  requireUnexecuted: boolean
): Promise<{ ok: true } | { ok: false; reason: string }> {
  let query = db.from("velora_action_requests")
    .update({ status: "sending", updated_at: new Date().toISOString() })
    .eq("id", actionId)
    .eq("status", expectedStatus);
  if (requireUnexecuted) query = query.is("executed_at", null);
  const { data, error } = await query.select("id").maybeSingle();
  if (error) return { ok: false, reason: "action_claim_failed" };
  if (!data?.id) return { ok: false, reason: expectedStatus === "approved"
    ? "action_already_claimed_or_not_approved"
    : "action_already_claimed_or_not_queued" };
  return { ok: true };
}

/** Atomically verify the owner digest/audit event and claim an approved manual email action. */
export async function claimApprovedEmailAction(
  db: any,
  actionId: string
): Promise<{ ok: true } | { ok: false; reason: string }> {
  const { data, error } = await db.rpc("velora_claim_approved_email_action", {
    p_action_id: actionId
  });
  if (error) return { ok: false, reason: "approval_digest_claim_failed" };
  if (data !== true) return { ok: false, reason: "approval_digest_missing_mismatch_or_action_already_claimed" };
  return { ok: true };
}

/** Atomically claim a queued automatic email action before provider work. */
export function claimQueuedEmailAction(db: any, actionId: string) {
  return claimEmailAction(db, actionId, "queued", false);
}


/** Route-level fail-closed preflight: check recipient safety, then atomically claim the action. */
export async function checkAndClaimEmailAction(
  db: any,
  input: { organizationId: string; recipient: string; businessOutreach: boolean; prospectId?: string | null },
  actionId: string,
  claimMode: "approved" | "queued"
): Promise<{ ok: true } | { ok: false; phase: "safety" | "claim"; reason: string }> {
  const safety = await checkOutboundRecipientSafety(db, input);
  if (!safety.ok) return { ok: false, phase: "safety", reason: safety.reason || "outbound_safety_blocked" };
  const claim = claimMode === "approved"
    ? await claimApprovedEmailAction(db, actionId)
    : await claimQueuedEmailAction(db, actionId);
  if (!claim.ok) return { ok: false, phase: "claim", reason: claim.reason };
  return { ok: true };
}

/** Invoke the provider callback only after the same route-level safety and claim gate passes. */
export async function claimAndSendEmailAction<T>(
  db: any,
  input: { organizationId: string; recipient: string; businessOutreach: boolean; prospectId?: string | null },
  actionId: string,
  claimMode: "approved" | "queued",
  send: () => Promise<T>
): Promise<{ ok: true; value: T } | { ok: false; phase: "safety" | "claim"; reason: string }> {
  const gate = await checkAndClaimEmailAction(db, input, actionId, claimMode);
  if (!gate.ok) return gate;
  return { ok: true, value: await send() };
}
