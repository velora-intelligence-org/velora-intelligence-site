import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../supabase/functions/velora-email-auto-sender/index.ts", import.meta.url), "utf8");

test("email sender fails closed unless the server-side emergency pause is explicitly released", () => {
  const pause = source.indexOf('VELORA_EMAIL_AUTOMATION_PAUSED');
  const send = source.indexOf('gmail.googleapis.com/gmail/v1/users/me/messages/send');
  assert.ok(pause >= 0, "server-side emergency pause must exist");
  assert.ok(send > pause, "pause must run before Gmail send");
  assert.ok(source.includes('if(env("VELORA_EMAIL_AUTOMATION_PAUSED") !== "false")'), "only an explicit false value should release the sender");
});

test("automatic email is restricted to verified low-risk business outreach", () => {
  assert.ok(source.includes('new Set(["business_outreach"])'), "job applications must remain approval-gated");
  assert.match(source, /prospect_verified!==true/);
  assert.match(source, /contact_basis!=="public_business_contact"/);
  assert.match(source, /risk_level==="high"/);
  assert.match(source, /requires_human_approval/);
  assert.match(source, /approval_required_for_external_messages/);
  assert.match(source, /max_auto_emails_per_day/);
  assert.match(source, /Math\.min\([^\n]*50/);
});
