export type AuditWriteResult = { error: unknown | null };
export type PendingStateCleanupResult = { error: unknown | null };

/**
 * Fail closed if the authorization-start audit cannot be persisted.
 * The OAuth state is still unconsumed at this point, so remove it before
 * returning an error. Never issue an authorization URL without its audit row.
 */
export async function writeAuthorizationStartedAudit(
  writeAudit: () => Promise<AuditWriteResult>,
  removePendingState: () => Promise<PendingStateCleanupResult>,
): Promise<void> {
  let auditError: unknown | null = null;
  try {
    const result = await writeAudit();
    auditError = result.error;
  } catch (error) {
    auditError = error;
  }

  if (auditError === null) return;

  let cleanupError: unknown | null = null;
  try {
    const cleanup = await removePendingState();
    cleanupError = cleanup.error;
  } catch (error) {
    cleanupError = error;
  }

  if (cleanupError !== null) {
    throw new Error("Authorization audit write failed and pending OAuth state cleanup also failed.");
  }
  throw new Error("Authorization audit write failed; pending OAuth state was removed.");
}
