import { withSupabase } from "npm:@supabase/server@1";
import { chooseUniqueSentMatch, headerValue, classifySuppression, classifyDeliveryNotification, extractDeliveryRecipient, uniqueActionIdForThread, pendingDeliveryLinkCandidates } from "./core.mjs";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SENDER = "odorhenry56@gmail.com";
const env = (k: string) => Deno.env.get(k) || "";
const json = (body: unknown, status = 200) => Response.json(body, { status });
function decode64(v: string) { return Uint8Array.from(atob(v), (c) => c.charCodeAt(0)); }
function decodeMimeText(value: string) {
  const normalized = String(value || "").replace(/-/g, "+").replace(/_/g, "/");
  const padded = normalized + "=".repeat((4 - normalized.length % 4) % 4);
  return new TextDecoder().decode(decode64(padded));
}
function extractMimeText(payload: any): string {
  const chunks: string[] = [];
  const mime = String(payload?.mimeType || "").toLowerCase();
  if (mime === "text/plain" && payload?.body?.data) chunks.push(decodeMimeText(payload.body.data));
  for (const part of payload?.parts || []) chunks.push(extractMimeText(part));
  return chunks.join("\n");
}
function payloadHeader(payload: any, name: string) {
  return (payload?.headers || []).find((h: any) => String(h.name || "").toLowerCase() === name.toLowerCase())?.value || "";
}
async function scanDeliveryNotifications(db: any, token: string, actions: any[]) {
  const result = { listed: 0, fetched: 0, inserted: 0, already_seen: 0, errors: 0, unlinked: 0, more_available: false, pages: 0 };
  const q = "from:(mailer-daemon OR postmaster) newer_than:30d";
  const { data: scanState, error: stateError } = await db.from("velora_email_delivery_scan_state")
    .select("next_page_token").eq("organization_id", ORG_ID).eq("mailbox_email", SENDER).maybeSingle();
  if (stateError) throw new Error("Could not load delivery-notification scan cursor.");
  let pageToken = scanState?.next_page_token || null;
  const pageBudget = 5;

  // Revisit pending notices on every run; conditional updates preserve human decisions.
  const { data: pendingRows, error: pendingError } = await db.from("velora_email_delivery_review")
    .select("id,gmail_thread_id,action_request_id,review_status")
    .eq("organization_id", ORG_ID).eq("mailbox_email", SENDER).eq("review_status", "pending")
    .limit(500);
  if (pendingError) throw new Error("Could not revisit pending delivery notifications.");
  for (const candidate of pendingDeliveryLinkCandidates(pendingRows || [], actions)) {
    const { error: linkError } = await db.from("velora_email_delivery_review")
      .update({ action_request_id: candidate.actionRequestId, review_status: "linked" })
      .eq("id", candidate.id).eq("review_status", "pending").is("action_request_id", null);
    if (linkError) result.errors++;
  }

  for (let page = 0; page < pageBudget; page++) {
    const pageUrl = "https://gmail.googleapis.com/gmail/v1/users/me/messages?q=" + encodeURIComponent(q) +
      "&maxResults=500" + (pageToken ? "&pageToken=" + encodeURIComponent(pageToken) : "");
    const list = await fetch(pageUrl, {
      headers: { Authorization: "Bearer " + token }, signal: AbortSignal.timeout(20000)
    });
    if (!list.ok) {
      // Gmail page tokens can expire. Restart from page one; the unique message
      // key makes the replay safe. Do not silently discard a persisted cursor.
      if (pageToken && list.status === 400) {
        const { error: resetError } = await db.from("velora_email_delivery_scan_state")
          .upsert({ organization_id: ORG_ID, mailbox_email: SENDER, next_page_token: null, updated_at: new Date().toISOString() },
            { onConflict: "organization_id,mailbox_email" });
        if (resetError) throw new Error("Expired delivery cursor could not be reset.");
        pageToken = null;
        page--;
        continue;
      }
      throw new Error("Gmail delivery-notification search failed with HTTP " + list.status);
    }
    const listing = await list.json();
    const refs = (listing.messages || []).filter((m: any) => m.id);
    result.pages++;
    result.listed += refs.length;
    if (!refs.length) {
      pageToken = listing.nextPageToken || null;
      const { error: cursorError } = await db.from("velora_email_delivery_scan_state")
        .upsert({ organization_id: ORG_ID, mailbox_email: SENDER, next_page_token: pageToken, updated_at: new Date().toISOString() },
          { onConflict: "organization_id,mailbox_email" });
      if (cursorError) result.errors++;
      if (!pageToken) break;
      continue;
    }

    const ids = refs.map((m: any) => String(m.id));
    const existingResult = await db.from("velora_email_delivery_review").select("gmail_message_id")
      .eq("organization_id", ORG_ID).eq("mailbox_email", SENDER).in("gmail_message_id", ids);
    if (existingResult.error) throw new Error("Could not check previously reviewed delivery notifications.");
    const seen = new Set((existingResult.data || []).map((x: any) => x.gmail_message_id));
    result.already_seen += seen.size;
    const pending = refs.filter((m: any) => !seen.has(String(m.id)));
    const batch = await Promise.all(pending.map(async (ref: any) => {
      try {
        const response = await fetch("https://gmail.googleapis.com/gmail/v1/users/me/messages/" + encodeURIComponent(ref.id) + "?format=full", {
          headers: { Authorization: "Bearer " + token }, signal: AbortSignal.timeout(15000)
        });
        if (!response.ok) throw new Error("Gmail message read failed with HTTP " + response.status);
        const message = await response.json();
        const payload = message.payload || {};
        const body = extractMimeText(payload);
        const subject = payloadHeader(payload, "Subject").slice(0, 300);
        const sender = payloadHeader(payload, "From").slice(0, 300);
        const diagnosticText = body.slice(0, 12000);
        const recipient = extractDeliveryRecipient(diagnosticText);
        const notificationKind = classifyDeliveryNotification(subject + "\n" + diagnosticText);
        const actionId = uniqueActionIdForThread(actions, String(message.threadId || ref.threadId || ""));
        return {
          organization_id: ORG_ID, mailbox_email: SENDER, gmail_message_id: String(message.id || ref.id),
          gmail_thread_id: String(message.threadId || ref.threadId || "") || null,
          action_request_id: actionId || null, recipient_email: recipient, notification_kind: notificationKind,
          diagnostic_code: (diagnosticText.match(/(?:Status|Diagnostic-Code):[^\n]{0,180}/i) || [])[0] || null,
          source_sender: sender, subject, evidence_excerpt: diagnosticText.slice(0, 1200),
          received_at: message.internalDate ? new Date(Number(message.internalDate)).toISOString() : null,
          review_status: actionId ? "linked" : "pending",
          evidence: { source: "gmail_delivery_notification_scan", automatic_suppression: false, recipient_extracted: !!recipient }
        };
      } catch (_e) { return null; }
    }));
    const rows = batch.filter(Boolean);
    result.fetched += rows.length;
    result.errors += batch.length - rows.length;
    if (rows.length) {
      const { data: insertedRows, error: insertError } = await db.from("velora_email_delivery_review").upsert(rows, {
        onConflict: "organization_id,mailbox_email,gmail_message_id", ignoreDuplicates: true
      }).select("gmail_message_id");
      if (insertError) result.errors += rows.length;
      else {
        result.inserted += (insertedRows || []).length;
        result.already_seen += rows.length - (insertedRows || []).length;
        result.unlinked += (insertedRows || []).filter((x: any) => {
          const row = rows.find((candidate: any) => candidate.gmail_message_id === x.gmail_message_id);
          return row && !row.action_request_id;
        }).length;
      }
    }

    // Persist continuation only after every detail read and database write on
    // this page succeeded. A retry replays the page and relies on the unique key.
    const nextToken = listing.nextPageToken || null;
    if (result.errors === 0) {
      const { error: cursorError } = await db.from("velora_email_delivery_scan_state")
        .upsert({ organization_id: ORG_ID, mailbox_email: SENDER, next_page_token: nextToken, updated_at: new Date().toISOString() },
          { onConflict: "organization_id,mailbox_email" });
      if (cursorError) result.errors++;
    }
    pageToken = nextToken;
    if (result.errors > 0 || !pageToken) break;
  }
  result.more_available = Boolean(pageToken);
  return result;
}

async function accessToken(db: any) {
  const clientId = env("GOOGLE_CLIENT_ID"), clientSecret = env("GOOGLE_CLIENT_SECRET"), keyText = env("GMAIL_TOKEN_ENCRYPTION_KEY");
  if (!clientId || !clientSecret || !keyText) throw new Error("Google OAuth server configuration is incomplete.");
  const { data: c, error } = await db.from("velora_gmail_connections").select("*").eq("organization_id", ORG_ID).eq("email", SENDER).eq("connection_status", "connected").maybeSingle();
  if (error || !c) throw new Error("The authorised Gmail connection is unavailable.");
  const keyBytes = decode64(keyText);
  if (keyBytes.length !== 32) throw new Error("Gmail encryption key is invalid.");
  const cryptoKey = await crypto.subtle.importKey("raw", keyBytes, { name: "AES-GCM" }, false, ["decrypt"]);
  const clear = await crypto.subtle.decrypt({ name: "AES-GCM", iv: decode64(c.refresh_token_iv) }, cryptoKey, decode64(c.refresh_token_ciphertext));
  const refreshToken = new TextDecoder().decode(clear);
  const response = await fetch("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" }, body: new URLSearchParams({ client_id: clientId, client_secret: clientSecret, refresh_token: refreshToken, grant_type: "refresh_token" }) });
  const data = await response.json();
  if (!response.ok || !data.access_token) throw new Error("Google token refresh failed.");
  if (data.refresh_token) {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const encrypted = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, cryptoKey, new TextEncoder().encode(String(data.refresh_token)));
    const encode = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes));
    const { error: rotationError } = await db.from("velora_gmail_connections").update({
      refresh_token_ciphertext: encode(new Uint8Array(encrypted)),
      refresh_token_iv: encode(iv),
      updated_at: new Date().toISOString()
    }).eq("id", c.id);
    if (rotationError) throw new Error("Google rotated refresh token could not be securely stored; operation stopped.");
  }
  return data.access_token as string;
}

const header = (msg: any, name: string) => (msg.payload?.headers || []).find((h: any) => String(h.name).toLowerCase() === name.toLowerCase())?.value || "";

function kindOf(from: string, subject: string, autoSubmitted: string) {
  if (/mailer-daemon|postmaster/i.test(from) || /(delivery status notification|undeliverable|returned mail|delivery (has )?failed|failure notice)/i.test(subject)) return "bounce";
  if ((autoSubmitted && autoSubmitted.toLowerCase() !== "no") || /(automatic reply|auto-?reply|out of office|autoreply)/i.test(subject)) return "acknowledgement";
  return "reply";
}

function classify(text: string) {
  if (/(unsubscribe|remove me|stop (emailing|contacting)|do not contact|don'?t contact|not interested)/i.test(text)) return "not_interested";
  if (/(how much|price|pricing|cost|fee|quote|rate)/i.test(text)) return "price_question";
  if (/(interested|call|meeting|schedule|scope|proposal|please send|more details|yes)/i.test(text)) return "interested";
  return "other_reply";
}


export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return json({ error: "POST required" }, 405);
    const db = ctx.supabaseAdmin;
    const since = new Date(Date.now() - 30 * 86400000).toISOString();
    const { data: uncertainActions, error: uncertainError } = await db.from("velora_action_requests")
      .select("id,application_id,payload,result,recipient,subject,created_at,updated_at")
      .eq("organization_id", ORG_ID).eq("action_type", "email").eq("status", "send_uncertain")
      .gte("updated_at", since).order("updated_at", { ascending: true }).limit(10);
    if (uncertainError) return json({ ok: false, error: "Could not load uncertain email actions." }, 500);

    const { data: actions, error: actionError } = await db.from("velora_action_requests").select("id,payload,result,recipient")
      .eq("organization_id", ORG_ID).eq("action_type", "email").eq("status", "executed").gte("executed_at", since)
      .order("executed_at", { ascending: false }).limit(40);
    if (actionError) return json({ ok: false, error: "Could not load sent email threads." }, 500);


    const { data: watch, error: watchError } = actions?.length
      ? await db.from("velora_email_watch").select("action_request_id,last_checked_at").in("action_request_id", actions.map((a: any) => a.id))
      : { data: [], error: null };
    if (watchError) return json({ ok: false, error: "Could not load email-watch checkpoints." }, 500);
    const last = new Map((watch || []).map((w: any) => [w.action_request_id, new Date(w.last_checked_at).getTime()]));
    const batch = [...(actions || [])].sort((a: any, b: any) => (last.get(a.id) || 0) - (last.get(b.id) || 0)).slice(0, 6);

    let token: string;
    try { token = await accessToken(db); } catch (e) { return json({ ok: false, error: String((e as Error).message) }, 200); }

    const reconciliation = { checked: 0, review_candidates: 0, not_found: 0, ambiguous: 0, errors: 0 };
    for (const action of uncertainActions || []) {
      try {
        const recipient = String(action.recipient || "").trim();
        const subject = String(action.subject || "").replace(/[\r\n"\\]/g, " ").replace(/\s+/g, " ").trim().slice(0, 120);
        const attemptedAt = Date.parse(action.updated_at || "");
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(recipient) || !subject || !Number.isFinite(attemptedAt)) {
          reconciliation.not_found++; continue;
        }
        const day = (ms: number) => new Date(ms).toISOString().slice(0, 10).replace(/-/g, "/");
        const query = "in:sent to:" + recipient + ' subject:"' + subject + '" after:' + day(attemptedAt - 86400000) + " before:" + day(attemptedAt + 86400000);
        const listResponse = await fetch("https://gmail.googleapis.com/gmail/v1/users/me/messages?q=" + encodeURIComponent(query) + "&maxResults=10", {
          headers: { Authorization: "Bearer " + token }, signal: AbortSignal.timeout(15000)
        });
        if (!listResponse.ok) throw new Error("Gmail Sent search failed with HTTP " + listResponse.status);
        const listing = await listResponse.json();
        const messages = [];
        for (const ref of (listing.messages || []).slice(0, 10)) {
          const detailResponse = await fetch("https://gmail.googleapis.com/gmail/v1/users/me/messages/" + encodeURIComponent(ref.id) + "?format=metadata&metadataHeaders=To&metadataHeaders=Subject", {
            headers: { Authorization: "Bearer " + token }, signal: AbortSignal.timeout(15000)
          });
          if (detailResponse.ok) messages.push(await detailResponse.json());
        }
        reconciliation.checked++;
        const match = chooseUniqueSentMatch(messages, action);
        if (match.status === "ambiguous") { reconciliation.ambiguous++; continue; }
        if (match.status !== "matched") { reconciliation.not_found++; continue; }

        const sentMessage = match.message;
        // Human-review only: a unique Sent match is evidence, not permission to
        // promote send_uncertain to executed or alter an application/action row.
        // The candidate is returned in aggregate counts; no status is changed.
        reconciliation.review_candidates++;
      } catch (_e) { reconciliation.errors++; }
    }

    const summary = { checked: 0, new_replies: 0, new_bounces: 0, new_acknowledgements: 0, opt_outs: 0, errors: 0 };
    for (const a of batch) {
      const threadId = a.result?.thread_id, ourId = a.result?.provider_message_id;
      let actionHadErrors = false;
      const markChecked = async () => {
        const { error } = await db.from("velora_email_watch").upsert({ action_request_id: a.id, last_checked_at: new Date().toISOString() });
        if (error) { summary.errors++; actionHadErrors = true; }
      };
      if (!threadId) { await markChecked(); continue; }
      try {
        const r = await fetch("https://gmail.googleapis.com/gmail/v1/users/me/threads/" + encodeURIComponent(threadId) + "?format=metadata&metadataHeaders=From&metadataHeaders=Subject&metadataHeaders=Auto-Submitted", { headers: { Authorization: "Bearer " + token }, signal: AbortSignal.timeout(15000) });
        if (!r.ok) { summary.errors++; actionHadErrors = true; continue; }
        const thread = await r.json();
        summary.checked++;
        const inbound = (thread.messages || []).filter((m: any) => m.id !== ourId && !header(m, "From").toLowerCase().includes(SENDER));
        if (inbound.length) {
          const rows = inbound.map((m: any) => {
            const from = header(m, "From"), subject = header(m, "Subject"), snippet = String(m.snippet || "").slice(0, 240);
            const kind = kindOf(from, subject, header(m, "Auto-Submitted"));
            const classification = kind === "reply" ? classify(subject + " " + snippet) : kind;
            const internalDate = Number(m.internalDate);
            return {
              organization_id: ORG_ID, action_request_id: a.id, thread_id: threadId,
              gmail_message_id: String(m.id), kind, classification,
              from_address: from.slice(0, 200), subject: subject.slice(0, 300), snippet,
              received_at: Number.isFinite(internalDate) ? new Date(internalDate).toISOString() : null,
              processing_status: "pending"
            };
          });
          // The database unique index on gmail_message_id is the concurrency
          // boundary. Repeated Gmail scans become harmless no-op upserts.
          const { error: intakeError } = await db.from("velora_email_events").upsert(rows, {
            onConflict: "gmail_message_id", ignoreDuplicates: true
          });
          if (intakeError) throw new Error("Could not durably enqueue inbound email events.");

          // SKIP LOCKED claim is atomic across overlapping cron invocations.
          const { data: claimed, error: claimError } = await db.rpc("velora_claim_email_events", {
            p_action_request_id: a.id, p_limit: 50
          });
          if (claimError) throw new Error("Could not claim pending inbound email events.");
          for (const event of claimed || []) {
            let eventError: string | null = null;
            const prospectId = a.payload?.prospect_id;
            if (event.kind === "bounce") {
              summary.new_bounces++;
              const { error } = await db.from("velora_action_requests").update({
                result: { ...(a.result || {}), delivery_status: "bounced", bounce_detected_at: new Date().toISOString() },
                updated_at: new Date().toISOString()
              }).eq("id", a.id);
              if (error) eventError = "bounce_action_update_failed";
            } else if (event.kind === "acknowledgement") {
              summary.new_acknowledgements++;
            } else {
              summary.new_replies++;
              if (prospectId) {
                const optOut = /(unsubscribe|remove me|stop (emailing|contacting)|do not contact|don'?t contact)/i.test(String(event.subject || "") + " " + String(event.snippet || ""));
                const { error } = await db.rpc("velora_mark_prospect_from_reply", {
                  p_prospect: prospectId,
                  p_status: optOut ? "do_not_contact" : "replied",
                  p_note: optOut ? "Explicit opt-out received. Do not email again." : "Reply received (" + event.classification + "). Owner to review."
                });
                if (error) eventError = optOut ? "prospect_opt_out_update_failed" : "prospect_reply_update_failed";
                if (optOut) summary.opt_outs++;
              }
            }

            const reason = classifySuppression(event.kind, event.subject || "", event.snippet || "");
            const suppressionEmail = String(a.recipient || "").trim().toLowerCase();
            if (!eventError && reason && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(suppressionEmail)) {
              const { error } = await db.rpc("velora_record_email_suppression", {
                p_organization_id: ORG_ID, p_email: suppressionEmail, p_reason: reason,
                p_source: "gmail_reply_monitor", p_source_message_id: event.gmail_message_id,
                p_source_thread_id: threadId,
                p_evidence: { subject: String(event.subject || "").slice(0,300), snippet: String(event.snippet || "").slice(0,240), action_request_id: a.id, classification: event.classification }
              });
              if (error) eventError = "suppression_record_failed";
            }

            const terminalStatus = eventError ? "review_required" : "completed";
            const { data: finished, error: finishError } = await db.rpc("velora_finish_email_event", {
              p_event_id: event.id, p_status: terminalStatus, p_error: eventError
            });
            if (finishError || finished !== true) {
              summary.errors++; actionHadErrors = true;
            }
            if (eventError) {
              summary.errors++; actionHadErrors = true;
            }
          }
        }
      } catch (_e) { summary.errors++; actionHadErrors = true; }
      // Do not advance the checkpoint after a partial/failed persistence pass.
      if (!actionHadErrors) await markChecked();
    }
    let deliveryReview: any = { listed: 0, fetched: 0, inserted: 0, already_seen: 0, errors: 0, unlinked: 0 };
    try { deliveryReview = await scanDeliveryNotifications(db, token, [...(actions || []), ...(uncertainActions || [])]); }
    catch (_e) { deliveryReview.errors++; }
    const allErrors = summary.errors + reconciliation.errors + deliveryReview.errors;
    return json({ ok: allErrors === 0, ...summary, reconciliation, delivery_review: deliveryReview,
      note: "No outbound messages are sent. Inbound reply events and delivery notifications are persisted for review; partial persistence failures are reported and their watch checkpoints are not advanced." }, allErrors === 0 ? 200 : 207);
  })
};
