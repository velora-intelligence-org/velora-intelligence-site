// Separate source-intake authorization for automated public-source ingestion.
// This is independent of sector_source_registry rights and never changes intake state.
export async function assertGlobalSourceIntakeAllowed(
  db: any,
  organizationId: string,
  sourceId: string,
  sourceName: string,
  sourceUrl: string,
  requiredActions: string[],
): Promise<string> {
  if (!Array.isArray(requiredActions) || requiredActions.length === 0 ||
      requiredActions.some((action) => typeof action !== "string" || !action.trim())) {
    throw new Error("Source-intake preflight requires explicit permitted actions.");
  }
  const { data, error } = await db.from("velora_global_source_intake")
    .select("id,organization_id,source_name,source_url,access_mode,rights_status,auth_required,automation_allowed,permitted_actions,status,connector_state")
    .eq("id", sourceId)
    .eq("organization_id", organizationId)
    .eq("source_name", sourceName)
    .eq("source_url", sourceUrl)
    .eq("access_mode", "public_feed")
    .eq("rights_status", "permitted")
    .eq("auth_required", false)
    .eq("automation_allowed", true)
    .eq("status", "connected")
    .eq("connector_state", "connected")
    .contains("permitted_actions", requiredActions)
    .maybeSingle();
  if (error) {
    throw new Error("Separate source-intake authorization could not be checked: " + error.message);
  }
  if (!data || data.id !== sourceId) {
    throw new Error("Separate source-intake authorization is absent, disabled, unpermitted, or lacks the required actions.");
  }
  return String(data.id);
}
