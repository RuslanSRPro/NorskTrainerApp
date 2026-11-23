export function ownsJob(
  jobOwnerId: string | null | undefined,
  authenticatedUserId: string,
): boolean {
  return authenticatedUserId.length > 0 &&
    typeof jobOwnerId === "string" &&
    jobOwnerId === authenticatedUserId;
}

// Item/source-check readiness is not whole-pipeline completion. While the
// supervisor is active, processing/ready/done are intermediate job states.
// Explicit final job statuses and jobs without a supervisor keep prior behavior.
export const SUPERVISOR_TERMINAL_STAGES: ReadonlySet<string> =
  new Set(["done", "needs_manual_review"]);

export function supervisorStillRunning(
  jobStatus: string | null | undefined,
  inferredExecutionState: string,
  supervisorStage: string | null | undefined,
): boolean {
  const stage = typeof supervisorStage === "string" ? supervisorStage.trim() : "";
  return inferredExecutionState === "completed" &&
    !["completed", "needs_manual_review", "failed", "cancelled", "canceled"].includes(String(jobStatus ?? "").toLowerCase()) &&
    stage.length > 0 &&
    !SUPERVISOR_TERMINAL_STAGES.has(stage);
}
