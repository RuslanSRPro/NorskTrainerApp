// C-1204-02: run with  node --experimental-strip-types --test tests/d10-supervisor-infra-wait.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  clearInfraWait, INFRA_WAIT_LIMIT_MS, INFRA_WAIT_SINCE_KEY, INFRA_WAIT_STEP_KEY, INFRA_WAIT_UNTIL_KEY,
  isInfraFailure, isInfraText, planInfraWait,
} from '../supabase/functions/_shared/d10-supervisor-infra-wait.ts';

test('infrastructure failures are recognised', () => {
  assert.equal(isInfraFailure({ network_error: 'fetch failed' }), true);
  assert.equal(isInfraFailure({ status: 546, data: {} }), true);
  assert.equal(isInfraFailure({ status: 503, data: {} }), true);
  assert.equal(isInfraFailure({ status: 500, data: { error: 'x' } }), true);
  assert.equal(isInfraFailure({ status: 200, data: { ok: false, error: 'Connection terminated due to connection timeout' } }), true);
  assert.equal(isInfraFailure({ status: 200, data: { ok: false, error: 'canceling statement due to statement timeout' } }), true);
  assert.equal(isInfraText('job startup timeout'), true);
});

test('deterministic failures and source quota are not infrastructure', () => {
  assert.equal(isInfraFailure({ status: 400, data: { error: 'IDENTITY_PREPARATION_FAILED' } }), false);
  assert.equal(isInfraFailure({ status: 200, data: { ok: false, error: 'duplicate key value violates unique constraint' } }), false);
  assert.equal(isInfraFailure({ status: 200, data: { source_deferred: true, reason: 'source_quota', error: 'timeout' } }), false);
  assert.equal(isInfraFailure(null), false);
});

test('a 3-hour outage: growing pauses, then the step goes on (no limit reached)', () => {
  const offsets: Record<string, number> = {};
  const start = 1_000_000;
  let now = start;
  const delays: number[] = [];
  while (now - start < 3 * 3600_000) {
    const plan = planInfraWait(offsets, now);
    assert.equal(plan.kind, 'wait');
    if (plan.kind !== 'wait') break;
    offsets[INFRA_WAIT_SINCE_KEY] = plan.sinceMs;
    offsets[INFRA_WAIT_STEP_KEY] = plan.step;
    offsets[INFRA_WAIT_UNTIL_KEY] = plan.untilMs;
    delays.push(plan.delayMs);
    now = plan.untilMs;
  }
  assert.deepEqual(delays.slice(0, 5), [60_000, 120_000, 300_000, 600_000, 900_000]);
  assert.ok(delays.slice(5).every((d) => d === 900_000));
  assert.ok(delays.length < 20, `${delays.length} tries in 3 h`);
  assert.equal(clearInfraWait(offsets), true);
  assert.deepEqual(offsets, {});
});

test('the wait never passes the limit and then reports limit_reached', () => {
  const offsets: Record<string, number> = {};
  const start = 5_000_000;
  let now = start;
  let last: ReturnType<typeof planInfraWait> | null = null;
  for (let i = 0; i < 100; i++) {
    last = planInfraWait(offsets, now);
    if (last.kind === 'limit_reached') break;
    assert.ok(last.untilMs <= start + INFRA_WAIT_LIMIT_MS);
    offsets[INFRA_WAIT_SINCE_KEY] = last.sinceMs;
    offsets[INFRA_WAIT_STEP_KEY] = last.step;
    offsets[INFRA_WAIT_UNTIL_KEY] = last.untilMs;
    now = last.untilMs;
  }
  assert.equal(last?.kind, 'limit_reached');
  assert.equal(now - start, INFRA_WAIT_LIMIT_MS);
});

test('clearInfraWait on a state without a wait changes nothing', () => {
  const offsets: Record<string, number> = { naob: 3 };
  assert.equal(clearInfraWait(offsets), false);
  assert.deepEqual(offsets, { naob: 3 });
});
