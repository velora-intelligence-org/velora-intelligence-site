import {
  buildVeloraAiSystemPrompt,
  normalizeVeloraAiStage,
  VELORA_AI_STAGES,
  isSafeVeloraTaskArtifactPath,
  canSaveVeloraProposalDraft,
  splitVeloraScopeEvidence,
} from "./velora-ai-stage-contract.ts";

Deno.test("all seven lifecycle stages have distinct operating instructions", () => {
  const prompts = VELORA_AI_STAGES.map((stage) => buildVeloraAiSystemPrompt(stage));
  if (prompts.length !== 7) throw new Error("Expected seven lifecycle stages");
  if (new Set(prompts).size !== 7) throw new Error("Stage prompts must be distinct");
  for (const prompt of prompts) {
    for (const required of ["Never fabricate", "UNKNOWN", "human approval", "untrusted data"]) {
      if (!prompt.toLowerCase().includes(required.toLowerCase())) {
        throw new Error("Missing global safety rule: " + required);
      }
    }
  }
});

Deno.test("stage normalization accepts known stages and rejects unknown values", () => {
  if (normalizeVeloraAiStage(undefined) !== "general") throw new Error("Omitted stage must preserve general-agent behavior");
  for (const stage of VELORA_AI_STAGES) {
    if (normalizeVeloraAiStage(stage) !== stage) throw new Error("Failed to normalize " + stage);
  }
  if (normalizeVeloraAiStage("submit") !== null) throw new Error("Unknown stage must fail closed");
  if (normalizeVeloraAiStage({ stage: "discover" }) !== null) throw new Error("Non-string stage must fail closed");
});

Deno.test("stage-specific controls remain present", () => {
  const verify = buildVeloraAiSystemPrompt("verify");
  if (!verify.includes("source_verified into verified_open")) throw new Error("Verification states must remain distinct");
  const qualify = buildVeloraAiSystemPrompt("qualify");
  if (!qualify.includes("personal CV fit")) throw new Error("Qualification must use business capability evidence");
  const reconcile = buildVeloraAiSystemPrompt("reconcile");
  if (!reconcile.includes("trusted provider/bank/contract evidence")) throw new Error("Revenue must require trusted evidence");
  const execute = buildVeloraAiSystemPrompt("execute");
  if (!execute.includes("do not take external actions")) throw new Error("Execution stage must remain planning-only");
});

Deno.test("every lifecycle specialist preserves global job listings without founder-profile filtering", () => {
  for (const stage of VELORA_AI_STAGES) {
    const prompt = buildVeloraAiSystemPrompt(stage);
    for (const required of [
      "Retain and display individual listings globally",
      "do not match, score, rank, filter or exclude a listing",
      "Do not infer eligibility or suitability from profile fit",
      "employer/platform-stated restrictions separately",
    ]) {
      if (!prompt.includes(required)) throw new Error(stage + " omitted global job-channel rule: " + required);
    }
  }
});
Deno.test("general mode preserves the complete legacy global job-channel policy", () => {
  const prompt = buildVeloraAiSystemPrompt(normalizeVeloraAiStage(undefined)!);
  for (const required of [
    "JOB CHANNEL POLICY: retain and display individual jobs, freelance projects and online work globally",
    "without matching, ranking, filtering or excluding them based on the founder's CV",
    "Do not infer eligibility from profile fit",
    "record employer-stated restrictions separately as facts to verify",
    "NO live web search or external browsing",
    "Approval Required",
  ]) {
    if (!prompt.includes(required)) throw new Error("Legacy general-agent instruction missing: " + required);
  }
});

Deno.test("qualification does not promote planned portfolio entries into past performance", () => {
  const qualify = buildVeloraAiSystemPrompt("qualify");
  if (!qualify.includes("planned or in-progress portfolio entries")) throw new Error("Portfolio work status must be respected");
  if (!qualify.includes("evidence URL alone does not prove the claim")) throw new Error("Evidence URL must not be treated as proof");
});

Deno.test("task-artifact path validation is workspace-scoped and rejects traversal", () => {
  const org = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
  if (!isSafeVeloraTaskArtifactPath(org, org + "/proposal.md")) throw new Error("Expected a workspace-scoped Markdown artifact to be allowed");
  if (!isSafeVeloraTaskArtifactPath(org, org + "/evidence/notes.txt")) throw new Error("Expected a nested text artifact to be allowed");
  if (isSafeVeloraTaskArtifactPath(org, "other-org/proposal.md")) throw new Error("Cross-workspace path must be rejected");
  if (isSafeVeloraTaskArtifactPath(org, org + "/../private.txt")) throw new Error("Path traversal must be rejected");
  if (isSafeVeloraTaskArtifactPath(org, org + "/scan.pdf")) throw new Error("Binary/PDF artifacts are not supported in this increment");
});

Deno.test("proposal draft persistence is opt-in and requires Prepare plus a selected opportunity", () => {
  const opportunityId = "4a2d9d85-6f0c-4e5e-9b67-8d55c4b1a201";
  if (!canSaveVeloraProposalDraft("prepare", false, "")) throw new Error("Draft persistence must remain optional");
  if (!canSaveVeloraProposalDraft("prepare", true, opportunityId)) throw new Error("Explicit Prepare draft request should be allowed");
  if (canSaveVeloraProposalDraft("execute", true, opportunityId)) throw new Error("Non-Prepare stages must not save proposals");
  if (canSaveVeloraProposalDraft("prepare", true, "")) throw new Error("A proposal draft requires a selected opportunity");
});

Deno.test("execution specialist respects accepted-scope and milestone evidence", () => {
  const execute = buildVeloraAiSystemPrompt("execute");
  if (!execute.includes("Treat draft/proposed scope as unapproved")) throw new Error("Draft scope must not be treated as approved");
  if (!execute.includes("milestone acceptance requires recorded acceptance evidence and accepted_at")) throw new Error("Milestone acceptance must require evidence");
  if (!execute.includes("Never update project, task, scope or milestone records")) throw new Error("AI must not mutate delivery records");
});

Deno.test("reconciliation does not treat mutable ledger flags as trusted payment proof", () => {
  const reconcile = buildVeloraAiSystemPrompt("reconcile");
  if (!reconcile.includes("mutable ledger status, verified_at and verified_by fields as reported evidence only")) throw new Error("Internal ledger flags must remain reported evidence");
  if (!reconcile.includes("independently verified bank/provider transaction")) throw new Error("Revenue needs independent provider/bank proof");
});


Deno.test("scope records are only classified as accepted with complete human acceptance evidence", () => {
  const records = [
    { id: "complete", status: "accepted", accepted_at: "2026-12-28T10:00:00Z", accepted_by_name: "Buyer", acceptance_evidence: "Signed acceptance record" },
    { id: "status-only", status: "accepted", accepted_at: null, accepted_by_name: null, acceptance_evidence: null },
    { id: "sent-only", status: "sent", accepted_at: null, accepted_by_name: null, acceptance_evidence: null },
    { id: "timestamp-only", status: "accepted", accepted_at: "2026-12-28T10:00:00Z", accepted_by_name: "", acceptance_evidence: "Email" },
    { id: "evidence-only", status: "accepted", accepted_at: "2026-12-28T10:00:00Z", accepted_by_name: "Buyer", acceptance_evidence: "  " },
  ];
  const result = splitVeloraScopeEvidence(records);
  if (result.accepted.length !== 1 || result.accepted[0].id !== "complete") {
    throw new Error("Only a fully evidenced human-accepted scope may enter accepted scope context");
  }
  if (result.proposedOrUnconfirmed.length !== 4) {
    throw new Error("All other scope records must remain proposed or unconfirmed");
  }
});
