const normalizeWorkflowLabel = (value: unknown) => String(value ?? "").normalize("NFKC").trim().toLowerCase().replace(/[\s-]+/g, "_");

const CV_APPLICATION_CATEGORIES = new Set([
  "employment",
  "remote_job",
  "remote_contract",
  "freelance_contract",
  "ai_evaluation",
  "ai_language_evaluation",
]);

/** Fail closed: only explicitly classified candidate-employment workflows may use CV preparation. */
export function isCvApplicationWorkflow(opportunity: {
  opportunity_category?: unknown;
  opportunity_type?: unknown;
  engagement_type?: unknown;
}): boolean {
  const category = normalizeWorkflowLabel(opportunity.opportunity_category);
  if (category) return CV_APPLICATION_CATEGORIES.has(category);

  const type = normalizeWorkflowLabel(opportunity.opportunity_type);
  const engagement = normalizeWorkflowLabel(opportunity.engagement_type);
  return /(^|_)(employment|job|freelance)(_|$)/.test(type)
    || /(^|_)(full_time|part_time|freelance)(_|$)/.test(engagement);
}
