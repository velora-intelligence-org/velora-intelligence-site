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
