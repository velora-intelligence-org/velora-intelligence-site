import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../supabase/functions/velora-email-reply-monitor/index.ts", import.meta.url), "utf8");
const start = source.indexOf("const reconciliation =");
const end = source.indexOf("const summary =", start);
assert.ok(start >= 0 && end > start, "uncertain-send reconciliation block must be present");
const block = source.slice(start, end);

test("a unique Gmail Sent match is review evidence, never automatic execution", () => {
  assert.match(block, /review_candidates\+\+/);
  assert.match(block, /Human-review only/);
  assert.doesNotMatch(block, /from\(["\']velora_action_requests["\']\)[\s\S]*?\.update\(/);
  assert.doesNotMatch(block, /status\s*:\s*["\']executed["\']/);
  assert.doesNotMatch(block, /velora_portal_submission_attempts/);
  assert.doesNotMatch(block, /velora_action_audit/);
  assert.doesNotMatch(block, /job_applications/);
});


test("reply monitor checks checkpoints and reports partial failures", () => {
  assert.match(source, /const \{ data: watch, error: watchError \}/);
  assert.match(source, /if \(watchError\) return json/);
  assert.match(source, /if \(!actionHadErrors\) await markChecked\(\)/);
  assert.match(source, /allErrors === 0 \? 200 : 207/);
  assert.doesNotMatch(source, /Read-only Gmail reconciliation/);
});

test("inbound events use unique durable intake and atomic worker claims", () => {
  assert.match(source, /onConflict: "gmail_message_id", ignoreDuplicates: true/);
  assert.match(source, /velora_claim_email_events/);
  assert.match(source, /velora_finish_email_event/);
  assert.match(source, /processing_status: "pending"/);
  assert.match(source, /const terminalStatus = eventError \? "review_required" : "completed"/);
  assert.doesNotMatch(source, /const \{ data: known, error: knownError \}/);
});

test("delivery notification pagination resumes from a persisted bounded cursor", () => {
  assert.match(source, /velora_email_delivery_scan_state/);
  assert.match(source, /pageBudget = 5/);
  assert.match(source, /pageToken=/);
  assert.match(source, /next_page_token: nextToken/);
  assert.match(source, /result.more_available = Boolean\(pageToken\)/);
  assert.match(source, /\.select\("gmail_message_id"\)/);
});
