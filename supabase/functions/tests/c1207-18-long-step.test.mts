// C-1207-18: the long continuation step (window 60 s), uncounted short timeouts, start check of the long step.
//   node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-18-long-step.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import test from 'node:test';
import assert from 'node:assert/strict';
import { reviewExpressions } from '../ai-enrichment-worker/expression-ai.ts';
import { riskReviewWindow, reviewDeferral, withRiskWindow, currentRiskWindowMaxMs, COUNTED_TIMEOUT_MIN_WINDOW_MS,
  CONTINUATION_CALL_BUDGET_MS, RISK_REVIEW_MAX_MS } from '../ai-enrichment-worker/review-risk.ts';
import { afterDeferral, CONTINUATION_TIMEOUT_LIMIT } from '../ai-enrichment-worker/review-continuation.ts';
import { continuationWaitOf } from '../_shared/d10-enrichment-residue-policy.ts';
(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://fake.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 's' } as Record<string, string>)[k];
(globalThis as any).__fakeSupabase = { from: () => ({}), rpc: async () => ({ data: null, error: null }) };
const { continuationWindowOfBody } = await import('../ai-enrichment-worker/index.ts');
const { continuationWindowOf } = await import('../job-enrichment-batch-worker/index.ts');
const { longStepAllowed } = await import('../pipeline-supervisor/index.ts');

test('long step start check: remaining tick time >= step limit + margin', () => {
  const o = { tickStartMs: 0, stepMs: 80000, safetyMs: 10000, tickLimitMs: 180000 };
  assert.equal(longStepAllowed({ ...o, nowMs: 90000 }), true);    // left 90 s == 80 + 10
  assert.equal(longStepAllowed({ ...o, nowMs: 90001 }), false);
  assert.equal(longStepAllowed({ ...o, nowMs: 0 }), true);
  // defaults: tick call limit 120 s -> only a tick that is at most 30 s old may start the long step
  assert.equal(longStepAllowed({ nowMs: 30000, tickStartMs: 0 }), true);
  assert.equal(longStepAllowed({ nowMs: 30001, tickStartMs: 0 }), false);
});

test('window parameters are validated (30..60 s integers only)', () => {
  for (const f of [continuationWindowOf, continuationWindowOfBody as any]) {
    const w = (v: unknown) => f === continuationWindowOf ? f(v) : f({ continuation_window_ms: v });
    assert.equal(w(60000), 60000); assert.equal(w(30000), 30000);
    assert.equal(w(29999), null); assert.equal(w(60001), null); assert.equal(w(1.5e4), null); assert.equal(w(undefined), null);
    assert.equal(w('abc'), null); assert.equal(w(45000.5), null);
  }
});

test('risk window: ordinary 30 s, long step 60 s, request scoped; the deadline still limits it', async () => {
  assert.equal(currentRiskWindowMaxMs(), undefined);
  assert.equal(riskReviewWindow(undefined, 0).timeoutMs, RISK_REVIEW_MAX_MS);
  await withRiskWindow(60000, async () => {
    assert.equal(currentRiskWindowMaxMs(), 60000);
    assert.equal(riskReviewWindow(undefined, 0).timeoutMs, 60000);
    assert.equal(riskReviewWindow(CONTINUATION_CALL_BUDGET_MS, 0).timeoutMs, 60000 < CONTINUATION_CALL_BUDGET_MS - 4000 ? 60000 : CONTINUATION_CALL_BUDGET_MS - 4000);
    assert.equal(riskReviewWindow(40000, 0).timeoutMs, 36000);
  });
  assert.equal(currentRiskWindowMaxMs(), undefined);   // does not leak to the next request
});

test('timeout in a short window is deferred as short_timeout, in the long window as timeout', async () => {
  const mkIn = (lemma: string) => ({ ref: 0, lemma, pos: 'expression', missing: ['translation_ua', 'translation_en'],
    context: JSON.stringify({ basis: 'expression', pos: 'expression', lemma, no_definition: true, definitions: ['x'], sources: [{ provider: 'NAOB', slug: 'x_1' }] }),
    answer: { lemma, translation_ua: ['переклад'], translation_en: ['translation'] } });
  const fetch0 = globalThis.fetch, deno0 = (globalThis as any).Deno;
  (globalThis as any).Deno = { env: { get: () => 'k' } };
  globalThis.fetch = (async () => { const e = new Error('aborted'); e.name = 'TimeoutError'; throw e; }) as any;
  try {
    const short = await leased(reviewExpressions)([mkIn('fint skal det være')] as any, undefined, undefined, undefined, { deadlineAt: Date.now() + 30000 });
    assert.equal(reviewDeferral(short.get(0)), 'short_timeout');
    assert.ok(COUNTED_TIMEOUT_MIN_WINDOW_MS > 30000);
    const long = await withRiskWindow(60000, () => leased(reviewExpressions)([mkIn('fint skal det være')] as any, undefined, undefined, undefined, { deadlineAt: Date.now() + 66000 }));
    assert.equal(reviewDeferral(long.get(0)), 'timeout');
  } finally { globalThis.fetch = fetch0; (globalThis as any).Deno = deno0; }
});

function store() {
  const st = { timeouts: 0, closed: null as null | string, released: 0 };
  return { st, s: {
    release: async (_id: string, _t: string, countTimeout: boolean) => { st.released++; if (countTimeout) st.timeouts++; return st.timeouts; },
    close: async (_id: string, _t: string, status: string) => { st.closed = status; },
  } as any };
}

test('short_timeout is never counted: any number of them leaves the proposal open; two real timeouts fail it', async () => {
  const { st, s } = store();
  for (let i = 0; i < 5; i++) assert.deepEqual(await afterDeferral(s, 'r', 't', 'short_timeout'), { final: false, timeouts: 0 });
  assert.equal(st.closed, null);
  assert.deepEqual(await afterDeferral(s, 'r', 't', 'timeout'), { final: false, timeouts: 1 });
  const last = await afterDeferral(s, 'r', 't', 'timeout');
  assert.equal(CONTINUATION_TIMEOUT_LIMIT, 2);
  assert.deepEqual(last, { final: true, timeouts: 2 });
  assert.equal(st.closed, 'failed');
});

test('wait kinds: short_timeout is a counted attempt (C-1215-03), a claimed one a counted wait (M310)', () => {
  assert.deepEqual(continuationWaitOf(['AI_REVIEW_DEFERRED: short_timeout 30000 ms']), null);
  assert.equal(continuationWaitOf(['AI_REVIEW_DEFERRED: timeout x'])?.counts, false);
  assert.equal(continuationWaitOf(['AI_REVIEW_DEFERRED: claimed retry_after_s=20'])?.counts, true);
});
