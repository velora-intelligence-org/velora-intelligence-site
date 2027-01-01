import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { extractApplicationMessage } from "../supabase/functions/velora-browser-application-package/core.mjs";

const endpoint = readFileSync(new URL("../supabase/functions/velora-browser-application-package/index.ts", import.meta.url), "utf8");

test("extracts only the explicit short application message from a structured application pack", () => {
  const draft = [
    "## Tailored CV",
    "PRIVATE CV CONTENT",
    "## Cover letter",
    "$cover$",
    "## Short application message",
    "I am based in Nigeria and fluent in Nigerian Pidgin. My classroom-teaching experience developed clear explanation and structured feedback skills.",
    "## Original Nigerian Pidgin evaluation sample",
    "This sample is for review only.",
    "## Submission checklist",
    "Attach the CV and press submit."
  ].join("\n");
  const message = extractApplicationMessage(draft);
  assert.match(message, /^I am based in Nigeria/);
  assert.doesNotMatch(message, /\$cover\$|PRIVATE CV|evaluation sample|Submission checklist/);
});

test("returns an ordinary plain-text application message unchanged", () => {
  const message = "I am available for the project and can complete the stated assessment.";
  assert.equal(extractApplicationMessage(message), message);
});

test("refuses to send a structured pack when no explicit message section exists", () => {
  assert.equal(extractApplicationMessage("## Tailored CV\nCV text\n## Submission checklist\nReview and send."), "");
});

test("refuses to send an unresolved placeholder inside the message section", () => {
  assert.equal(extractApplicationMessage("## Short application message\n$cover1$"), "");
});

test("caps extracted application messages at 12,000 characters", () => {
  const source = "## Short application message\n" + "A".repeat(13000);
  assert.equal(extractApplicationMessage(source).length, 12000);
});

test("browser package uses the safe extractor instead of passing the whole internal draft", () => {
  assert.match(endpoint, /applicationText:\s*extractApplicationMessage\(String\(app\.application_draft \|\| ""\)\)/);
  assert.doesNotMatch(endpoint, /applicationText:\s*app\.application_draft/);
});

test("requires the persisted route-verification flag before exporting any browser package", () => {
  assert.match(endpoint, /app\.submission_route_verified !== true/);
  assert.match(endpoint, /An independently verified official application route is required/);
});

test("never falls back from a missing verified route to the discovery URL", () => {
  assert.match(endpoint, /new URL\(String\(app\.verified_submission_url\)\)/);
  assert.doesNotMatch(endpoint, /verified_submission_url\s*\|\|\s*app\.source_url/);
});
