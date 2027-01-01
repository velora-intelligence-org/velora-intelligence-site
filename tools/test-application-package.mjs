import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { extractApplicationMessage, resolveVerifiedSubmissionTarget } from "../supabase/functions/velora-browser-application-package/core.mjs";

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
  assert.match(endpoint, /resolveVerifiedSubmissionTarget\(app\.submission_route_verified, app\.verified_submission_url\)/);
  assert.match(endpoint, /verified, credential-free HTTPS application route is required/);
});

test("never falls back from a missing verified route to the discovery URL", () => {
  assert.equal(endpoint.includes("app.verified_submission_url || app.source_url"), false);
  assert.equal(endpoint.includes("app.verified_submission_url||app.source_url"), false);
  assert.match(endpoint, /resolveVerifiedSubmissionTarget/);
});


test("verified application target requires the independent database flag and credential-free HTTPS", () => {
  assert.equal(resolveVerifiedSubmissionTarget(false, "https://jobs.example/app"), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, ""), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, "not a URL"), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, "http://jobs.example/app"), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, "https://user:pass@jobs.example/app"), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, "https://jobs.example/app").hostname, "jobs.example");
});

test("package endpoint uses shared CORS policy and permits authenticated internal queue calls without Origin", () => {
  assert.match(endpoint, /isAllowedVeloraOrigin\(origin\)/);
  assert.match(endpoint, /if \(origin && !isAllowedVeloraOrigin\(origin\)\)/);
  assert.match(endpoint, /veloraCorsHeaders\(origin, "POST, OPTIONS"\)/);
  assert.doesNotMatch(endpoint, /Access-Control-Allow-Origin["']?\s*:\s*["']\*/);
});
