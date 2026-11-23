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
  context: { createdAt?: string | null; executionCompleted?: boolean; nowMs?: number } = {},
): boolean {
  if (inferredExecutionState !== "completed") return false;
  if (["completed", "needs_manual_review", "failed", "cancelled", "canceled"].includes(String(jobStatus ?? "").toLowerCase())) {
    return false;
  }
  const stage = typeof supervisorStage === "string" ? supervisorStage.trim() : "";
  if (stage.length > 0) return !SUPERVISOR_TERMINAL_STAGES.has(stage);
  // C-1123-10 (23.11.2026, jobs 5ee60cbf / 2978d2bd): a NEW job before the supervisor picks it up (cron, up to a minute)
  // has no supervisor row, while the item trigger (recalculate_lexeme_processing_job) already writes 'done' and
  // finished_at when the first items are checked - the app showed "ready" after 10-30 s and the job went on. Without a
  // supervisor row a job counts as finished only when the supervisor recorded it (summary.execution_completed) or when
  // it is old (> 30 min: legacy jobs without a supervisor keep the prior behaviour).
  if (context.executionCompleted === true) return false;
  const created = Date.parse(String(context.createdAt ?? ""));
  return Number.isFinite(created) && (context.nowMs ?? Date.now()) - created < 30 * 60 * 1000;
}
