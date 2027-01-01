export type WorkspaceLookupResult<T> = { data: T | null; error: unknown | null };
export type WorkspaceAuthorizationLookups = {
  findOrganization: (organizationId: string) => Promise<WorkspaceLookupResult<{ id: string; owner_id: string }>>;
  findMembership: (organizationId: string, userId: string) => Promise<WorkspaceLookupResult<{ role: string }>>;
};
export type WorkspaceAuthorizationDecision = "allowed" | "not_found" | "forbidden";

/**
 * Only a workspace owner or administrator may start a marketplace connection.
 * Both lookups are scoped to the exact requested organization and authenticated user.
 * Preserve the deployed endpoint's 404 organization and 403 membership-denial behavior.
 */
export async function authorizeWorkspaceConnection(
  organizationId: string,
  userId: string,
  lookups: WorkspaceAuthorizationLookups,
): Promise<WorkspaceAuthorizationDecision> {
  const organizationResult = await lookups.findOrganization(organizationId);
  if (organizationResult.error || !organizationResult.data) return "not_found";
  const membershipResult = await lookups.findMembership(organizationId, userId);
  if (membershipResult.error) return "forbidden";
  const role = String(membershipResult.data?.role || "").toLowerCase();
  return organizationResult.data.owner_id === userId || ["owner", "admin"].includes(role)
    ? "allowed"
    : "forbidden";
}
