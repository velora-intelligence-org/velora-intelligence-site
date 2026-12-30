import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { extractApplicationMessage, resolveVerifiedSubmissionTarget } from "../supabase/functions/velora-browser-application-package/core.mjs";

const endpoint = readFileSync(new URL("../supabase/functions/velora-browser-application-package/index.ts", import.meta.url), "utf8");
const core = readFileSync(new URL("../supabase/functions/velora-browser-application-package/core.mjs", import.meta.url), "utf8");
const browserConsole = readFileSync(new URL("../browser-agent-console.html", import.meta.url), "utf8");
const submissionHub = readFileSync(new URL("../submission-hub.html", import.meta.url), "utf8");
const routeMigration = readFileSync(new URL("../supabase/migrations/20261229220000_require_independent_submission_route_verification.sql", import.meta.url), "utf8");
const routeSqlTest = readFileSync(new URL("../supabase/tests/unverified_submission_route_candidates_test.sql", import.meta.url), "utf8");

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

test("requires an explicitly verified official route and never falls back to a discovery URL", () => {
  assert.match(endpoint, /resolveVerifiedSubmissionTarget\(app\.submission_route_verified, app\.verified_submission_url\)/);
  assert.match(endpoint, /A verified, credential-free HTTPS submission route is required/);
  assert.doesNotMatch(endpoint, /app\.verified_submission_url \|\| app\.source_url/);
});

test("rejects credentials and non-HTTPS destinations for verified routes", () => {
  assert.match(core, /target\.protocol !== "https:"/);
  assert.match(core, /target\.username \|\| target\.password/);
});


test("allows the canonical production origin without widening CORS to arbitrary origins", () => {
  assert.match(endpoint, /"https:\/\/velora-intelligence-site\.vercel\.app"/);
  assert.match(endpoint, /if \(origin && !allowedOrigins\.has\(origin\)\)/);
  assert.doesNotMatch(endpoint, /Access-Control-Allow-Origin["']?\s*:\s*["']\*/);
});

test("owner-facing route forms save candidates and cannot self-certify them", () => {
  for (const source of [browserConsole, submissionHub]) {
    assert.match(source, /candidate_submission_url/);
    assert.match(source, /submission_route_verified:false/);
    assert.doesNotMatch(source, /submission_route_verified:true/);
    assert.match(source, /verified_submission_url:null/);
  }
  assert.match(browserConsole, /pending independent verification/);
  assert.match(submissionHub, /Independent route verification is still required/);
});

test("database route verification is restricted to an isolated verifier identity", () => {
  assert.match(routeMigration, /CREATE ROLE velora_route_verifier NOLOGIN/);
  assert.match(routeMigration, /REVOKE velora_route_verifier FROM service_role,authenticated,anon/);
  assert.match(routeMigration, /Only an independently authenticated route verifier can set or change a verified application route/);
  assert.match(routeMigration, /GRANT UPDATE\(verified_submission_url,submission_route_verified,submission_route_verified_at\)/);
  assert.match(routeMigration, /GRANT UPDATE\(verified_submission_url,submission_route_verified,route_verified_at\)/);
  assert.match(routeMigration, /candidate_submission_url=COALESCE\(candidate_submission_url,verified_submission_url\)/);
  assert.match(routeMigration, /submission_route_verified=false/);
  assert.ok(routeSqlTest.includes("authenticated user unexpectedly self-verified a route"));
  assert.ok(routeSqlTest.includes("service_role unexpectedly self-verified a route"));
  assert.ok(routeSqlTest.includes("SET ROLE velora_route_verifier"));
});


test("browser package target requires the verified route flag and verified URL", async () => {
  const { resolveVerifiedSubmissionTarget } = await import("../supabase/functions/velora-browser-application-package/core.mjs");
  assert.equal(resolveVerifiedSubmissionTarget(false, "https://jobs.example/app"), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, ""), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, "not a URL"), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, "http://jobs.example/app"), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, "https://user:pass@jobs.example/app"), null);
  assert.equal(resolveVerifiedSubmissionTarget(true, "https://jobs.example/app?x=1").toString(), "https://jobs.example/app?x=1");
});

test("browser package never falls back to the ordinary source URL", () => {
  assert.match(endpoint, /resolveVerifiedSubmissionTarget\(app\.submission_route_verified, app\.verified_submission_url\)/);
  assert.doesNotMatch(endpoint, /verified_submission_url\s*\|\|\s*app\.source_url/);
  assert.match(endpoint, /A verified, credential-free HTTPS submission route is required/);
  assert.match(endpoint, /autoSubmitAllowed:\s*false/);
  assert.match(endpoint, /routeMode:\s*"fill_and_review"/);
});

test("browser package CORS allows only explicitly listed origins including canonical Vercel", () => {
  assert.match(endpoint, /"https:\/\/velora-intelligence-site\.vercel\.app"/);
  assert.doesNotMatch(endpoint, /odorhenry002\.github\.io|velora-intelligence-site\.netlify\.app/,
    "legacy GitHub Pages and Netlify origins must not retain access to the production package function");

  assert.match(endpoint, /allowedOrigins\.has\(origin\)/);
  assert.match(endpoint, /if \(origin && !allowedOrigins\.has\(origin\)\)/);
  assert.doesNotMatch(endpoint, /Access-Control-Allow-Origin["']?\s*:\s*["']\*["']/);
  assert.match(endpoint, /Access-Control-Allow-Origin/);
  assert.match(endpoint, /Vary["']?\s*:\s*["']Origin/);
});
