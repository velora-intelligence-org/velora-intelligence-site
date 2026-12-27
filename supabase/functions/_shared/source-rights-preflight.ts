// Exact-row, service-role-only gate for scheduled source ingestion.
export async function assertScheduledSourceAllowed(
  db: any, organizationId: string, sourceName: string, sourceUrl: string, requiredFields: string[],
): Promise<string> {
  if (!Array.isArray(requiredFields) || requiredFields.length === 0 ||
      requiredFields.some((field) => typeof field !== "string" || !field.trim())) {
    throw new Error("Scheduled importer must declare its non-empty source field scope.");
  }
  const { data, error } = await db.rpc("velora_assert_source_ingestion_allowed", {
    p_organization_id: organizationId, p_source_name: sourceName,
    p_source_url: sourceUrl, p_required_fields: requiredFields,
  });
  if (error) throw new Error("Scheduled source rights preflight denied ingestion: " + error.message);
  if (typeof data !== "string" || !data) throw new Error("Scheduled source rights preflight returned no registry identity.");
  return data;
}
export async function assertCanadaBuysAllowed(db: any, organizationId: string, sourceId: string, sourceName: string, sourceUrl: string): Promise<void> {
  const { data, error } = await db.from("velora_global_source_intake")
    .select("id,rights_status,automation_allowed,auth_required,permitted_actions,adapter_config")
    .eq("id", sourceId).eq("organization_id", organizationId).maybeSingle();
  if (error || !data) throw new Error("CanadaBuys source-intake authorization unavailable; ingestion denied.");
  const actions = Array.isArray(data.permitted_actions) ? data.permitted_actions : [];
  const adapter = data.adapter_config && typeof data.adapter_config === "object" ? data.adapter_config : {};
  if (data.rights_status !== "permitted" || data.automation_allowed !== true || data.auth_required !== false ||
      !actions.includes("ingest") || adapter.format !== "csv" || adapter.parser !== "canadabuys_csv_v1") {
    throw new Error("CanadaBuys source-intake authorization is revoked, incomplete, or not approved for CSV ingestion.");
  }
  await assertScheduledSourceAllowed(db, organizationId, sourceName, sourceUrl,
    ["title","description","source_url","source_record_id","published_at","deadline_at","buyer_or_counterparty","country","sector"]);
}
export async function assertOpportunityOriginAllowed(db: any, organizationId: string, sourceName: string, opportunityUrl: string): Promise<void> {
  let target: URL;
  try { target = new URL(opportunityUrl); } catch { throw new Error("Opportunity source URL is invalid; verification denied."); }
  if (target.protocol !== "https:" || target.username || target.password) throw new Error("Opportunity source URL is unsafe; verification denied.");
  const { data, error } = await db.from("sector_source_registry")
    .select("source_url,enabled,rights_status,access_mode,health_status,permitted_fields")
    .eq("organization_id", organizationId).eq("source_name", sourceName);
  if (error || !Array.isArray(data) || data.length === 0) throw new Error("Originating source registry row unavailable; verification denied.");
  const allowed = data.some((row: any) => {
    try {
      const registered = new URL(String(row.source_url || ""));
      const host = target.hostname.toLowerCase(), registeredHost = registered.hostname.toLowerCase();
      const hostMatches = host === registeredHost || host.endsWith("." + registeredHost);
      const fields = Array.isArray(row.permitted_fields) ? row.permitted_fields : [];
      return hostMatches && row.enabled === true && ["open_data","permission_granted","licensed"].includes(row.rights_status) &&
        row.access_mode === "public_no_key" && row.health_status === "healthy" &&
        fields.includes("title") && fields.includes("source_url");
    } catch { return false; }
  });
  if (!allowed) throw new Error("Originating source is not currently authorized for public automatic verification.");
}
