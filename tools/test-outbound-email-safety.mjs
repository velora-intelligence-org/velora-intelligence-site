import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const cases = [
  ["automatic sender", "supabase/functions/velora-email-auto-sender/index.ts"],
  ["manual dispatcher", "supabase/functions/velora-action-dispatcher/index.ts"],
];

for (const [name, path] of cases) {
  test(name + " checks suppression/live prospect safety before Gmail send", async () => {
    const source = await readFile(path, "utf8");
    assert.match(source, /import\s*\{[^}]*\b(?:checkAndClaimEmailAction|claimAndSendEmailAction|sendWithOutboundSafety)\b/s);
    const guardCandidates = ["await claimAndSendEmailAction(", "await checkAndClaimEmailAction(", "await sendWithOutboundSafety("].map(value => source.indexOf(value)).filter(value => value >= 0);
    const guard = guardCandidates.length ? Math.min(...guardCandidates) : -1;
    if (name === "automatic sender") {
      assert.match(source, /checkAndClaimEmailAction/, "automatic route must use the shared suppression-and-claim preflight");
      assert.match(source, /await checkAndClaimEmailAction\([\s\S]*?action\.id,"queued"\)/, "automatic route must atomically claim queued actions after safety checks");
      assert.match(source, /if\(!preflight\.ok\)/, "automatic route must stop when safety or claim fails");
    }
    const providerSend = source.indexOf("https://gmail.googleapis.com/gmail/v1/users/me/messages/send");
    assert.ok(guard >= 0, "safety guard must be present");
    assert.ok(providerSend > guard, "provider callback must be declared after the safety wrapper");
    if (source.includes("sendWithOutboundSafety") || source.includes("claimAndSendEmailAction")) {
      assert.match(source, /if\(!guardedSend\.ok\)/, "blocked safety result must be handled");
      if (name === "manual dispatcher") {
        const blockedAt = source.indexOf("if(!guardedSend.ok)");
        const blockedEnd = source.indexOf("\n   }", blockedAt);
        assert.ok(blockedAt >= 0 && blockedEnd > blockedAt, "manual blocked branch must be present");
        assert.ok(source.slice(blockedAt, blockedEnd).includes("return json(req,409,"), "manual route must return conflict when blocked");
      } else {
        assert.match(source, /if\(!guardedSend\.ok\)[\s\S]*?continue;/, "automatic sender must skip a blocked item");
        assert.match(source, /status:"held"/, "automatic sender must hold a blocked item");
      }
    } else {
      assert.match(source, /if\(!safety\.ok\)/, "failed safety result must be handled before sending");
    }
  });
}

test("prospect approval migration fails closed when required fields are null", async () => {
  const migration = await readFile("supabase/migrations/20261224235000_velora_email_suppressions.sql", "utf8");
  assert.match(migration, /new\.verification_status is distinct from 'verified'/i);
  assert.match(migration, /new\.contact_basis is distinct from 'public_business_contact'/i);
});

test("unmatched Gmail delivery notices enter a review queue without suppressing recipients", async () => {
  const monitor = await readFile("supabase/functions/velora-email-reply-monitor/index.ts", "utf8");
  const migration = await readFile("supabase/migrations/20261224235000_velora_email_suppressions.sql", "utf8");
  const start = monitor.indexOf("async function scanDeliveryNotifications");
  const end = monitor.indexOf("async function accessToken", start);
  assert.ok(start >= 0 && end > start, "delivery scan function must be present");
  const scanner = monitor.slice(start, end);
  assert.match(scanner, /users\/me\/messages\?q=/);
  assert.match(scanner, /velora_email_delivery_review/);
  assert.match(scanner, /automatic_suppression:\s*false/);
  assert.match(scanner, /result\.more_available = Boolean\(pageToken\)/);
  assert.doesNotMatch(scanner, /velora_record_email_suppression/);
  assert.match(migration, /create table if not exists public\.velora_email_delivery_review/i);
  assert.match(migration, /revoke all on table public\.velora_email_delivery_review from public, anon, authenticated/i);
});


test("manual dispatcher restores approval only for pre-provider OAuth failure and quarantines uncertain provider outcomes", async () => {
  const source = await readFile("supabase/functions/velora-action-dispatcher/index.ts", "utf8");
  const claim = source.indexOf("await claimAndSendEmailAction(");
  const gate = claim;
  const provider = source.indexOf("https://gmail.googleapis.com/gmail/v1/users/me/messages/send");
  assert.ok(claim >= 0 && provider > claim, "manual route must run the shared safety-and-claim gate before the provider callback");
  assert.match(source, /kind==="oauth_error"[\s\S]*?status:"approved"/, "OAuth failure before Gmail send may safely restore approval");
  assert.match(source, /kind==="provider_error"[\s\S]*?status:"send_uncertain"/, "provider failure must enter send_uncertain");
  assert.match(source, /const result=\{provider:"gmail",provider_message_id:sent\.id[\s\S]*?status:"executed",executed_at:/, "execution requires a provider message ID");
  assert.match(source, /status:"executed",executed_at:[\s\S]*?\.eq\("id",action\.id\)\.eq\("status","sending"\)/, "successful completion must only update the action still owned in sending state");
  assert.doesNotMatch(source, /kind==="provider_error"[\s\S]{0,500}status:"approved"/, "provider failure must never reset to approved");
});

test("automatic sender quarantines all post-send-start failures and never retries them as queued", async () => {
  const source = await readFile("supabase/functions/velora-email-auto-sender/index.ts", "utf8");
  const claim = source.indexOf("await checkAndClaimEmailAction(");
  const sendStarted = source.indexOf("sendStarted=true;");
  const provider = source.indexOf("https://gmail.googleapis.com/gmail/v1/users/me/messages/send");
  assert.ok(claim >= 0 && sendStarted > claim && provider > sendStarted, "automatic action must be claimed before provider call");
  assert.match(source, /if\(classifyProviderOutcome\(response\.ok,\s*data\?\.id\) !== "accepted"\)[\s\S]*?status:"send_uncertain"/, "provider response without confirmed acceptance and message ID must be quarantined");
  assert.match(source, /status:"send_uncertain",result:diagnostic[\s\S]*?\.eq\("id",action\.id\)\.eq\("status","sending"\)/, "provider uncertainty transition must only update the claimed sending row");
  assert.match(source, /status:sendStarted\?"unknown":"failed"/, "attempt record must distinguish pre-send from uncertain send");
  assert.match(source, /status:classifySendFailure\(sendStarted\)/, "exceptions must use the shared pre-send versus post-send classifier");
  const reconciliation = await readFile("supabase/functions/_shared/outbound-email-reconciliation.test.ts", "utf8");
  assert.match(reconciliation, /post-send-start exceptions are quarantined/);
  assert.match(reconciliation, /pre-send exceptions are held/);
  assert.match(source, /\.eq\("status","sending"\)/, "final state update must only affect the claimed sending row");
  assert.doesNotMatch(source, /status:sendStarted\?"queued"/, "uncertain sends must not be requeued automatically");
});


test("automatic sender uses executable uncertainty classifiers and review-only reconciliation helpers", async () => {
  const source = await readFile("supabase/functions/velora-email-auto-sender/index.ts", "utf8");
  const helper = await readFile("supabase/functions/_shared/outbound-email-reconciliation.ts", "utf8");
  const tests = await readFile("supabase/functions/_shared/outbound-email-reconciliation.test.ts", "utf8");
  assert.match(source, /classifySendFailure/);
  assert.match(source, /classifyProviderOutcome\(response\.ok,\s*data\?\.id\)/);
  assert.match(helper, /status:\s*"review_candidate"/);
  assert.match(helper, /status:\s*"ambiguous"/);
  assert.match(helper, /never changes action state or authorizes a retry/i);
  assert.match(tests, /post-send-start exceptions are quarantined/);
  assert.match(tests, /multiple matching sent messages ambiguous/);
  assert.match(tests, /rejects wrong recipient, wrong subject and out-of-window/);
});


test("both send routes quarantine Gmail-accepted messages when action finalization is not confirmed", async () => {
  for (const path of [
    "supabase/functions/velora-action-dispatcher/index.ts",
    "supabase/functions/velora-email-auto-sender/index.ts"
  ]) {
    const source = await readFile(path, "utf8");
    assert.match(source, /status:"executed"[\s\S]*?\.select\("id"\)\.maybeSingle\(\)/,
      "success finalization must return the updated action row");
    assert.match(source, /finalizeError\|\|!finalized\?\.id[\s\S]*?status:"send_uncertain"/,
      "missing finalization confirmation must remain quarantined");
    assert.match(source, /Do not retry; reconcile the Sent mailbox and action record/,
      "diagnostic must explicitly prohibit retry");
  }
});


test("uncertain Gmail reconciliation is evidence-only and never promotes action state", async () => {
  const monitor = await readFile("supabase/functions/velora-email-reply-monitor/index.ts", "utf8");
  const start = monitor.indexOf("for (const action of uncertainActions || [])");
  const end = monitor.indexOf("const summary =", start);
  assert.ok(start >= 0 && end > start, "uncertain-action reconciliation block must exist");
  const block = monitor.slice(start, end);
  assert.match(block, /reconciliation\.review_candidates\+\+/);
  assert.doesNotMatch(block, /\.update\s*\(|\.insert\s*\(|\.upsert\s*\(|\.rpc\s*\(/,
    "Sent-mail matching must not mutate action, application, audit, or prospect records");
  assert.doesNotMatch(block, /status:\s*["']executed["']/,
    "a Gmail Sent match is not permission to mark the action executed");
  assert.doesNotMatch(block, /provider_acceptance_reconciled:\s*true/);
});


test("read-only Gmail reconciliation endpoint is owner-authenticated and cannot mutate or send", async () => {
  const route = await readFile("supabase/functions/_shared/email-reconciliation-review-handler.ts", "utf8");


  assert.ok(route.includes("replace(/^Bearer" + String.fromCharCode(92) + "s+/i, \"\")"), "Bearer prefix must be stripped using a whitespace matcher");
  assert.ok(route.includes(".replace(/[" + String.fromCharCode(92) + "r" + String.fromCharCode(92) + "n]/g, \" \").replace(/" + String.fromCharCode(92) + "s+/g, \" \").trim()"), "subject header normalization must collapse CR/LF and whitespace");
  assert.match(route, /auth\.getUser\(bearer\)/);
  assert.match(route, /organization\.owner_id !== authData\.user\.id/);
  const ownerCheck = route.indexOf("organization.owner_id !== authData.user.id");
  const actionStatusCheck = route.indexOf('action.status !== "send_uncertain"');
  assert.ok(ownerCheck >= 0 && actionStatusCheck > ownerCheck, "workspace ownership must be checked before revealing action status");
  assert.match(route, /status === 204 \? null/);
  assert.match(route, /signal: AbortSignal\.timeout\(15000\)/);

  assert.match(route, /connection\.scopes\.includes\("https:\/\/www\.googleapis\.com\/auth\/gmail\.readonly"\)/);
  assert.match(route, /buildSentMailboxQuery/);
  assert.match(route, /findSentMessageForReview/);
  assert.match(route, /action_status_unchanged: true/);
  assert.doesNotMatch(route, /\.update\s*\(|\.insert\s*\(|\.upsert\s*\(|\.rpc\s*\(/,
    "reconciliation review must not write to Supabase");
  assert.doesNotMatch(route, /messages\/send|status:\s*["']executed["']/,
    "reconciliation review must never send or promote an action");
});

test("manual dispatcher CORS is restricted to known Velora origins", async () => {
  const source = await readFile("supabase/functions/velora-action-dispatcher/index.ts", "utf8");
  assert.match(source, /const ALLOWED_ORIGINS = new Set/);
  assert.match(source, /Origin not allowed/);
  assert.doesNotMatch(source, /Access-Control-Allow-Origin["']\s*:\s*["']\*["']/);
  assert.match(source, /if\(origin&&!ALLOWED_ORIGINS\.has\(origin\)\)/);
});
