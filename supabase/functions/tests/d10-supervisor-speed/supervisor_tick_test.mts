// D10 27.10.2026 (agreed, speed): when may a supervisor tick start another step of a job.
// Run from the project root:
//   node --experimental-strip-types --test supabase/functions/tests/d10-supervisor-speed/supervisor_tick_test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
const t = await import('../../_shared/d10-supervisor-tick.ts');

test('continue after a plain success of any stage (orchestrator, enrichment, audit)', () => {
  assert.equal(t.continueAfterStep({ stage: 'enrichment', step: 'enrichment[ordbokene]', classification: 'success' }), true);
  assert.equal(t.continueAfterStep({ stage: 'orchestrator', step: 'job-orchestrator', classification: 'success',
    orchestrator_incomplete: true, source_checks_remaining: 40 }), true);
  assert.equal(t.continueAfterStep({ stage: 'audit', step: 'expression-root-refresh', classification: 'success' }), true);
});

test('stop on a wait or an error: retry cooldown, retryable / blocked, lock of another run', () => {
  assert.equal(t.continueAfterStep({ stage: 'enrichment', classification: 'retryable_error', retry_after_cooldown: true }), false);
  assert.equal(t.continueAfterStep({ stage: 'enrichment', classification: 'success', retry_after_cooldown: true }), false);
  assert.equal(t.continueAfterStep({ stage: 'orchestrator', classification: 'success', orchestrator_skipped: true }), false);
  assert.equal(t.continueAfterStep({ stage: 'audit', classification: 'blocked_manual_review' }), false);
  assert.equal(t.continueAfterStep({ job_id: 'x', error: 'boom' }), false);
});

test('stop at a terminal stage or when there is nothing to do', () => {
  assert.equal(t.continueAfterStep({ stage: 'done', classification: 'success' }), false);
  assert.equal(t.continueAfterStep({ stage: 'needs_manual_review', classification: 'success' }), false);
  assert.equal(t.continueAfterStep({ stage: 'done', action: 'skipped', reason: 'already terminal' }), false);
  assert.equal(t.continueAfterStep({ stage: 'audit', action: 'no-op', classification: 'success' }), false);
  assert.equal(t.continueAfterStep(null), false);
});

// C-1123-25: wait inside the tick for a close moment (quota window / next retry of a source check)
const base = { tickStartMs: 0, stepStartBudgetMs: 40000, lockStaleMs: 60000 };
test('a close moment inside the step-start budget -> wait for it (plus a small margin)', () => {
  assert.equal(t.waitInsideTickMs({ ...base, nowMs: 10000, lastLockRenewMs: 8000, dueAtMs: 18000 }), 8300);
});
test('due already -> only the margin', () => {
  assert.equal(t.waitInsideTickMs({ ...base, nowMs: 10000, lastLockRenewMs: 9000, dueAtMs: 5000 }), 300);
});
test('the next step would start after the step-start budget -> no wait (next cron tick, as before)', () => {
  assert.equal(t.waitInsideTickMs({ ...base, nowMs: 35000, lastLockRenewMs: 34000, dueAtMs: 41000 }), 0);
});
test('safety net: the lock would grow too old before the next renewal -> no wait', () => {
  // with the real constants (budget 40 s < lock 60 s - 15 s) the budget check already prevents it
  assert.equal(t.waitInsideTickMs({ ...base, lockStaleMs: 40000, nowMs: 20000, lastLockRenewMs: 0, dueAtMs: 26000 }), 0);
});
test('no known moment -> no wait', () => {
  assert.equal(t.waitInsideTickMs({ ...base, nowMs: 1000, lastLockRenewMs: 0, dueAtMs: null }), 0);
  assert.equal(t.waitInsideTickMs({ ...base, nowMs: 1000, lastLockRenewMs: 0, dueAtMs: Number.NaN }), 0);
});
