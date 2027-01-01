import { classifySendFailure, classifyProviderOutcome, findSentMessageForReview, buildSentMailboxQuery } from "./outbound-email-reconciliation.ts";

Deno.test("pre-send exceptions are held, not treated as uncertain sends", () => {
  if (classifySendFailure(false) !== "held") throw new Error("pre-send failure must be held");
});

Deno.test("post-send-start exceptions are quarantined as uncertain", () => {
  if (classifySendFailure(true) !== "send_uncertain") throw new Error("post-send-start failure must be uncertain");
});

Deno.test("provider acceptance requires HTTP success and a non-empty Gmail message ID", () => {
  if (classifyProviderOutcome(true, "gmail-id") !== "accepted") throw new Error("valid provider acceptance rejected");
  for (const [ok, id] of [[false, "gmail-id"], [true, ""], [true, null], [true, undefined]] as const) {
    if (classifyProviderOutcome(ok, id) !== "send_uncertain") throw new Error("unconfirmed provider outcome was accepted");
  }
});

const baseMessage = {
  id: "gmail-message-1",
  threadId: "gmail-thread-1",
  internalDate: "1798200000000",
  payload: { headers: [
    { name: "To", value: "Accounts <billing@example.com>" },
    { name: "Subject", value: "Invoice follow-up" }
  ] }
};

Deno.test("reconciliation produces a review candidate for one exact recipient/subject/time match", () => {
  const result = findSentMessageForReview({
    recipient: "billing@example.com",
    subject: " Invoice   follow-up ",
    notBeforeMs: 1798199999000,
    notAfterMs: 1798200001000,
    messages: [baseMessage]
  });
  if (result.status !== "review_candidate" || result.messageId !== baseMessage.id)
    throw new Error("expected one review candidate: " + JSON.stringify(result));
});

Deno.test("reconciliation leaves multiple matching sent messages ambiguous", () => {
  const result = findSentMessageForReview({
    recipient: "billing@example.com",
    subject: "Invoice follow-up",
    notBeforeMs: 1798199999000,
    notAfterMs: 1798200001000,
    messages: [baseMessage, { ...baseMessage, id: "gmail-message-2" }]
  });
  if (result.status !== "ambiguous" || result.candidateIds.length !== 2)
    throw new Error("multiple matches must remain ambiguous");
});

Deno.test("reconciliation rejects wrong recipient, wrong subject and out-of-window messages", () => {
  const result = findSentMessageForReview({
    recipient: "billing@example.com",
    subject: "Invoice follow-up",
    notBeforeMs: 1798200000001,
    notAfterMs: 1798200001000,
    messages: [
      { ...baseMessage, id: "wrong-recipient", payload: { headers: [
        { name: "To", value: "other@example.com" }, { name: "Subject", value: "Invoice follow-up" }
      ] } },
      { ...baseMessage, id: "wrong-subject", payload: { headers: [
        { name: "To", value: "billing@example.com" }, { name: "Subject", value: "Different" }
      ] } },
      baseMessage
    ]
  });
  if (result.status !== "no_match") throw new Error("non-matching messages must not be linked");
});

Deno.test("Sent mailbox query is restricted to Sent and a bounded UTC calendar window", () => {
  const query = buildSentMailboxQuery({
    recipient: "Billing@Example.com",
    notBeforeMs: Date.parse("2026-12-24T23:59:00.000Z"),
    notAfterMs: Date.parse("2026-12-25T00:01:00.000Z")
  });
  if (query !== "in:sent to:billing@example.com after:2026/12/24 before:2026/12/26")
    throw new Error("unexpected bounded Sent query: " + query);
});

Deno.test("Sent mailbox query rejects malformed recipients and invalid windows", () => {
  for (const input of [
    { recipient: "not-an-email", notBeforeMs: 1000, notAfterMs: 2000 },
    { recipient: "a@example.com", notBeforeMs: 2000, notAfterMs: 1000 },
    { recipient: "a@example.com", notBeforeMs: -1, notAfterMs: 1000 }
  ]) {
    let rejected = false;
    try { buildSentMailboxQuery(input); } catch { rejected = true; }
    if (!rejected) throw new Error("invalid reconciliation query input was accepted");
  }
});
