export function emailAddresses(value) {
  return String(value || "").match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi)?.map(x => x.toLowerCase()) || [];
}
export function normalizedSubject(value) {
  return String(value || "").replace(/\s+/g, " ").trim().toLowerCase();
}
export function headerValue(message, name) {
  const headers = message?.payload?.headers || [];
  return headers.find(h => String(h.name || "").toLowerCase() === String(name).toLowerCase())?.value || "";
}
/** Exact recipient + subject + near-time match; ambiguous results never auto-resolve. */
export function chooseUniqueSentMatch(messages, action, windowMs = 10 * 60 * 1000) {
  const expectedRecipient = emailAddresses(action?.recipient)[0];
  const expectedSubject = normalizedSubject(action?.subject);
  const attemptedAt = Date.parse(action?.updated_at || "");
  if (!expectedRecipient || !expectedSubject || !Number.isFinite(attemptedAt)) return { status: "insufficient_data", matches: [] };
  const matches = (messages || []).filter(message => {
    const recipients = emailAddresses(headerValue(message, "To"));
    const subject = normalizedSubject(headerValue(message, "Subject"));
    const sentAt = Number(message?.internalDate);
    return recipients.includes(expectedRecipient) && subject === expectedSubject &&
      Number.isFinite(sentAt) && Math.abs(sentAt - attemptedAt) <= windowMs;
  });
  if (matches.length === 1) return { status: "matched", message: matches[0], matches };
  return { status: matches.length ? "ambiguous" : "not_found", matches };
}

/** Only explicit, high-confidence signals create durable suppression records. */
export function classifySuppression(kind, subject, snippet) {
  const text = String(subject || "") + " " + String(snippet || "");
  if (kind === "bounce") {
    if (/(abuse report|spam complaint|reported as spam|user complaint|complaint feedback loop)/i.test(text)) return "complaint";
    if (/(5\.1\.1|5\.1\.2|550 5\.1\.1|550 5\.1\.2|address not found|user unknown|recipient not found|domain.*nxdomain|no such domain|mailbox does not exist|permanent delivery failure)/i.test(text)) return "hard_bounce";
    return null;
  }
  if (kind === "reply" && /(unsubscribe|remove me|stop (emailing|contacting)|do not contact|don't contact)/i.test(text)) return "unsubscribe";
  return null;
}


export function extractDeliveryRecipient(text) {
  const value = String(text || "");
  const match = value.match(/(?:Final-Recipient|Original-Recipient):\s*rfc822;\s*([^\s<>]+)/i)
    || value.match(/(?:your message wasn't delivered to|wasn't delivered to|was not delivered to|your message to)\s+([A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,})/i);
  const email = match?.[1]?.replace(/[;,)>]+$/, "").toLowerCase() || "";
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ? email : null;
}

/** Classifies delivery diagnostics for human review; never creates suppression by itself. */
export function classifyDeliveryNotification(text) {
  const value = String(text || "");
  if (/(5\.1\.1|5\.1\.2|user unknown|recipient not found|invalid recipient|address not found|no such user|mailbox does not exist|nxdomain|no such domain|domain.{0,40}(couldn't|could not) be found)/i.test(value)) return "hard_bounce_candidate";
  if (/(5\.2\.2|mailbox.{0,20}full|quota exceeded|inbox is full)/i.test(value)) return "mailbox_full";
  if (/(5\.4\.1|5\.7\.1|message blocked|access denied|policy rejection|not permitted to send)/i.test(value)) return "policy_block";
  if (/(4\.\d+\.\d+|temporary problem|temporary failure|delivery delayed|delivery delay|retry for|try again later)/i.test(value)) return "temporary_delay";
  return "ambiguous_failure";
}

/** Return an action ID only when a Gmail thread maps to exactly one action. */
export function uniqueActionIdForThread(actions, threadId) {
  if (!threadId) return null;
  const matches = (actions || []).filter(action =>
    String(action?.result?.thread_id || "") === String(threadId)
  );
  return matches.length === 1 ? String(matches[0].id) : null;
}


/** Select only pending, unlinked delivery notices with exactly one matching action.
 * Reviewed, dismissed, already-linked, and ambiguous notices are never candidates.
 */
export function pendingDeliveryLinkCandidates(rows, actions) {
  return (rows || []).flatMap(row => {
    if (row?.review_status !== "pending" || row?.action_request_id || !row?.gmail_thread_id || !row?.id) return [];
    const actionId = uniqueActionIdForThread(actions, row.gmail_thread_id);
    return actionId ? [{ id: String(row.id), actionRequestId: actionId }] : [];
  });
}
