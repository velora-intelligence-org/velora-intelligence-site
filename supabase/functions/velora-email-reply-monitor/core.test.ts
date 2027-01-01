import { classifySuppression } from "./core.mjs";
const cases = [
  ["permanent address failure","bounce","Undeliverable: delivery failed","550 5.1.1 address not found","hard_bounce"],
  ["NXDOMAIN domain failure","bounce","Delivery Status Notification","domain NXDOMAIN","hard_bounce"],
  ["spam complaint","bounce","Abuse report","reported as spam","complaint"],
  ["temporary deferral","bounce","Delivery delayed","temporary failure; retry later",null],
  ["generic bounce","bounce","Delivery Status Notification","message could not be delivered",null],
  ["generic undeliverable wording without permanent diagnostic","bounce","Undeliverable","Delivery could not be completed",null],
  ["explicit unsubscribe","reply","Re: Partnership","Please unsubscribe me","unsubscribe"],
  ["explicit stop request","reply","Re: Partnership","Stop contacting me","unsubscribe"],
  ["mere disinterest","reply","Re: Partnership","Not interested at this time",null],
  ["ordinary reply","reply","Re: Partnership","Can you send more details?",null]
];
for (const [name,kind,subject,snippet,expected] of cases) {
  Deno.test("suppression classification: " + name, () => {
    const actual=classifySuppression(kind,subject,snippet);
    if(actual!==expected) throw new Error("expected "+expected+", got "+actual);
  });
}


import { classifyDeliveryNotification, extractDeliveryRecipient } from "./core.mjs";
const deliveryCases = [
  ["5.1.1 invalid mailbox","550 5.1.1 User Unknown","hard_bounce_candidate"],
  ["NXDOMAIN","domain example.invalid couldn't be found","hard_bounce_candidate"],
  ["mailbox full","554 5.2.2 mailbox full","mailbox_full"],
  ["temporary retry","temporary problem; Gmail will retry for 2 hours","temporary_delay"],
  ["policy block","550 5.4.1 Recipient address rejected: Access denied","policy_block"],
  ["spam policy block","550 5.7.1 message blocked","policy_block"],
  ["generic delivery failure","message could not be delivered","ambiguous_failure"]
];
for (const [name, diagnostic, expected] of deliveryCases) {
  Deno.test("delivery review classification: " + name, () => {
    const actual = classifyDeliveryNotification(diagnostic);
    if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
  });
}
Deno.test("extract final recipient from DSN", () => {
  const actual = extractDeliveryRecipient(`Final-Recipient: rfc822; Partner@Example.com\nStatus: 5.1.1`);
  if (actual !== "partner@example.com") throw new Error("unexpected recipient " + actual);
});
Deno.test("extract recipient from readable DSN sentence", () => {
  const actual = extractDeliveryRecipient("Your message wasn't delivered to Person@example.com because address not found");
  if (actual !== "person@example.com") throw new Error("unexpected recipient " + actual);
});

import { uniqueActionIdForThread } from "./core.mjs";
Deno.test("links a delivery notice only when its thread has one action", () => {
  const actions = [{ id: "a1", result: { thread_id: "t1" } }];
  if (uniqueActionIdForThread(actions, "t1") !== "a1") throw new Error("unique match not linked");
});
Deno.test("leaves ambiguous and missing thread matches unlinked", () => {
  const actions = [{ id: "a1", result: { thread_id: "t1" } }, { id: "a2", result: { thread_id: "t1" } }];
  if (uniqueActionIdForThread(actions, "t1") !== null) throw new Error("ambiguous match was linked");
  if (uniqueActionIdForThread(actions, "t2") !== null) throw new Error("missing match was linked");
});


import { pendingDeliveryLinkCandidates } from "./core.mjs";
Deno.test("pending delivery notifications are revisited and linked only for one matching action", () => {
  const rows = [
    { id: "r1", gmail_thread_id: "t1", review_status: "pending", action_request_id: null },
    { id: "r2", gmail_thread_id: "t2", review_status: "pending", action_request_id: null },
    { id: "r3", gmail_thread_id: "t3", review_status: "pending", action_request_id: null }
  ];
  const actions = [
    { id: "a1", result: { thread_id: "t1" } },
    { id: "a2", result: { thread_id: "t2" } },
    { id: "a3", result: { thread_id: "t2" } }
  ];
  const candidates = pendingDeliveryLinkCandidates(rows, actions);
  if (JSON.stringify(candidates) !== JSON.stringify([{ id: "r1", actionRequestId: "a1" }]))
    throw new Error("pending notice candidates were not uniquely resolved: " + JSON.stringify(candidates));
});
Deno.test("pending delivery relinking never overwrites reviewed, dismissed, or already linked notices", () => {
  const rows = [
    { id: "r1", gmail_thread_id: "t1", review_status: "reviewed", action_request_id: null },
    { id: "r2", gmail_thread_id: "t1", review_status: "dismissed", action_request_id: null },
    { id: "r3", gmail_thread_id: "t1", review_status: "pending", action_request_id: "existing-action" }
  ];
  const actions = [{ id: "a1", result: { thread_id: "t1" } }];
  if (pendingDeliveryLinkCandidates(rows, actions).length !== 0)
    throw new Error("reviewed/dismissed/already-linked notice was selected for mutation");
});
