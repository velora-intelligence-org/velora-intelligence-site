export type ProtectedImporterStatus = "failed" | "skipped" | "succeeded";

export function classifyProtectedImporterResult(
  responseOk: boolean,
  payload: any,
  run: any
): { status: ProtectedImporterStatus; reason?: string } {
  if (!responseOk || payload?.ok !== true || payload?.error) {
    return { status: "failed", reason: String(payload?.error ?? payload?.message ?? "Protected importer request failed.") };
  }
  if (payload?.skipped === true) return { status: "skipped" };
  if (typeof payload?.run_id !== "string" || !payload.run_id) {
    return { status: "failed", reason: "Protected importer did not return a finalized run ID." };
  }
  if (!run || run.id !== payload.run_id || run.status !== "succeeded" || run.result_summary?.finalization_confirmed !== true) {
    return { status: "failed", reason: "Protected importer response was not backed by a successful transactional-finalization ledger record." };
  }
  return { status: "succeeded" };
}


export function hasDiscoveryPermission(
  organization: any,
  membership: any,
  userId: string,
  expectedOrganizationId: string
): boolean {
  if (!organization || organization.id !== expectedOrganizationId || organization.name !== "VELORA INTELLIGENCE") return false;
  if (!userId) return false;
  const role = String(membership?.role ?? "").trim().toLowerCase();
  return organization.owner_id === userId || role === "owner" || role === "admin";
}
