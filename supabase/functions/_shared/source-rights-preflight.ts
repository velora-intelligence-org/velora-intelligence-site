// Exact-row, service-role-only gate for scheduled source ingestion.
export async function assertScheduledSourceAllowed(
  db: any,
  organizationId: string,
  sourceName: string,
  sourceUrl: string,
  requiredFields: string[],
): Promise<string> {
  if (!Array.isArray(requiredFields) || requiredFields.length === 0 ||
      requiredFields.some((field) => typeof field !== "string" || !field.trim())) {
    throw new Error("Scheduled importer must declare its non-empty source field scope.");
  }
  const { data, error } = await db.rpc("velora_reserve_source_ingestion", {
    p_organization_id: organizationId,
    p_source_name: sourceName,
    p_source_url: sourceUrl,
    p_required_fields: requiredFields,
  });
  if (error) throw new Error("Scheduled source reservation denied ingestion: " + error.message);
  if (typeof data !== "string" || !data) {
    throw new Error("Scheduled source reservation returned no registry identity.");
  }
  return data;
}
export async function recordScheduledSourcePreflightFailure(
  db: any,
  organizationId: string,
  sourceName: string,
  importerKey: string,
  sourceUrl: string,
  requiredFields: string[],
  failure: unknown,
): Promise<void> {
  const now = new Date().toISOString();
  const message = failure instanceof Error ? failure.message : String(failure ?? "Source-rights preflight denied ingestion.");
  const { error } = await db.from("sector_source_runs").insert({
    organization_id: organizationId,
    source_registry_id: null,
    source_name: sourceName,
    importer_key: importerKey,
    trigger_type: "scheduled",
    status: "failed",
    idempotency_key: crypto.randomUUID(),
    attempt_number: 1,
    fetched_count: 0,
    candidate_count: 0,
    inserted_count: 0,
    duplicate_count: 0,
    rejected_count: 0,
    error_count: 1,
    error_summary: ("Source-rights preflight denied before network request: " + message).slice(0, 1000),
    result_summary: {
      blocked_before_request: true,
      source_url: sourceUrl,
      required_fields: requiredFields,
    },
    started_at: now,
    completed_at: now,
    created_by: null,
  });
  if (error) throw new Error("Could not record blocked source preflight: " + error.message);
}
