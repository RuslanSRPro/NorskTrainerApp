// D10 27.10.2026 (agreed, speed): may a supervisor tick start another step of
// the same job after this step result? Only after a plain success that is not
// a wait (retry cooldown, lock of another run, terminal stage, nothing to do).
// Pure function, shared by pipeline-supervisor and its tests.
export function continueAfterStep(result: Record<string, unknown> | null | undefined): boolean {
  if (!result || result.classification !== 'success') return false;
  if (result.action === 'skipped' || result.action === 'no-op') return false;
  if (result.orchestrator_skipped === true) return false;
  if (result.retry_after_cooldown === true) return false;
  const stage = String(result.stage ?? '');
  if (stage === 'done' || stage === 'needs_manual_review') return false;
  return true;
}

// C-1123-25 (agreed 25.11; query 694: 60 of 96 min between steps - 29 min NAOB quota waits, 30 min "orchestrator
// incomplete, next tick"): when a job only waits for a moment that is close (the quota window / the next retry of a
// source check), the tick waits for it and goes on, instead of the next cron tick (up to a minute later).
// Returns how long to wait (ms), 0 = stop the tick as before. Never starts a step after the step-start budget and
// never lets the job lock age past lockStaleMs - lockMarginMs (the lock is renewed at the next step).
export function waitInsideTickMs(a: { nowMs: number; tickStartMs: number; stepStartBudgetMs: number;
  lastLockRenewMs: number; lockStaleMs: number; dueAtMs: number | null; marginMs?: number; lockMarginMs?: number }): number {
  if (a.dueAtMs === null || !Number.isFinite(a.dueAtMs)) return 0;
  const wait = Math.max(0, a.dueAtMs - a.nowMs) + (a.marginMs ?? 300);
  if (a.nowMs + wait > a.tickStartMs + a.stepStartBudgetMs) return 0;
  if (a.nowMs + wait - a.lastLockRenewMs > a.lockStaleMs - (a.lockMarginMs ?? 15000)) return 0;
  return wait;
}
