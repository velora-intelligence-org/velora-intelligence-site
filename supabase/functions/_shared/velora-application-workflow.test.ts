import { isCvApplicationWorkflow } from "./velora-application-workflow.ts";

Deno.test("explicit employment and candidate contract categories use CV preparation", () => {
  for (const opportunity_category of ["employment", "remote_job", "remote_contract", "freelance_contract", "ai_evaluation", "AI language evaluation"]) {
    if (!isCvApplicationWorkflow({ opportunity_category })) throw new Error("Expected supported category: " + opportunity_category);
  }
});

Deno.test("commercial contracts, procurement and referral opportunities never enter CV preparation", () => {
  for (const opportunity_category of ["procurement_tender", "public_procurement", "partner_referral", "affiliate_program", "digital_commerce", "supplier_contract"]) {
    if (isCvApplicationWorkflow({ opportunity_category, opportunity_type: "contract employment" })) throw new Error("Commercial category must take precedence: " + opportunity_category);
  }
});

Deno.test("unknown and missing workflow classifications fail closed", () => {
  for (const opportunity of [{}, { opportunity_category: "unknown" }, { opportunity_type: "contract" }, { engagement_type: "contract" }]) {
    if (isCvApplicationWorkflow(opportunity)) throw new Error("Unknown workflow must not enter CV preparation");
  }
});

Deno.test("legacy unclassified records require an explicit employment-like type or engagement", () => {
  if (!isCvApplicationWorkflow({ opportunity_type: "Remote part-time / contract employment" })) throw new Error("Employment type should be accepted");
  if (!isCvApplicationWorkflow({ engagement_type: "full_time" })) throw new Error("Full-time engagement should be accepted");
  if (!isCvApplicationWorkflow({ engagement_type: "part_time" })) throw new Error("Part-time engagement should be accepted");
});
