// C-1207-18: the long continuation step of job-enrichment-batch-worker as a handler (enqueueExpressionAiFallbackEnrichment):
// with the window only the items with an open continuation are called (one each, at most two, at most two at a time =
// two high reviews), the rest of the page is NOT called and keeps the page open (residue_waiting); without the window the
// page runs as before (parts of three, no window).
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-18-batch-long-step.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';

const JOB = '33333333-3333-3333-3333-333333333333';
const ids = ['e1', 'e2', 'e3', 'e4', 'e5'];
const items = ids.map((e, i) => ({ id: `i${i + 1}`, expression_id: e, normalized_lemma: e, surface_form: e, match_type: 'token',
  current_stage: 'semantic_audit' }));
let open: string[] = [];
let outcomes: Array<{ item: string; status: string }> = [];
const ok = (data: unknown) => Promise.resolve({ data, error: null });
const rpc = (name: string, a: any) => {
  switch (name) {
    case 'd10_family_enrichment_items_page_v1': return ok({ ok: true, items, total: items.length });
    case 'd10_same_card_primary_items_v1': return ok(a.p_item_ids.map((x: string) => ({ item_id: x, primary_item_id: x })));
    case 'd10_job_open_review_continuations_v1': return ok(open);
    case 'd10_enrichment_residue_attempts_v1': return ok([]);
    case 'd10_claim_enrichment_budget_v1': return ok(a.p_item_ids.map((x: string) => ({ item_id: x, started_at: 't' })));
    case 'd10_record_enrichment_outcome_v1': outcomes.push({ item: a.p_item_id, status: a.p_status }); return ok(true);
    case 'd10_enrichment_residue_summary_v1': {
      const done = new Set(outcomes.filter(o => o.status === 'done').map(o => o.item));
      return ok({ ok: true, waiting: a.p_item_ids.filter((x: string) => !done.has(x)).length, failed: 0 });
    }
    default: return ok(null);
  }
};
const q: any = {}; for (const m of ['select', 'eq', 'in', 'is', 'order', 'limit', 'range', 'not']) q[m] = () => q;
q.maybeSingle = () => ok(null); q.single = q.maybeSingle; q.then = (r: any, j: any) => ok([]).then(r, j);
(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://fake.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 's' } as Record<string, string>)[k];
(globalThis as any).__fakeSupabase = { from: () => q, rpc };

let calls: any[] = []; let active = 0; let maxActive = 0;
(globalThis as any).fetch = async (url: unknown, init: any) => {
  assert.match(String(url), /\/functions\/v1\/ai-enrichment-worker$/);
  const body = JSON.parse(init.body); calls.push(body);
  active++; maxActive = Math.max(maxActive, active);
  await new Promise(r => setTimeout(r, 30));
  active--;
  return new Response(JSON.stringify({ ok: true, processed: body.expression_ids.map((e: string) => ({ id: e, skipped: true })), errors: [] }));
};
const B = await import('../job-enrichment-batch-worker/index.ts');
const reset = (o: string[]) => { open = o; outcomes = []; calls = []; active = 0; maxActive = 0; };

test('long step: only the continuations (max 2, one each, two at a time); the rest waits and keeps the page open', async () => {
  reset(['e2', 'e4', 'e5']);
  const r: any = await B.enqueueExpressionAiFallbackEnrichment(JOB, 0, 15, 60000);
  assert.equal(calls.length, 2);
  assert.deepEqual(calls.map(c => c.expression_ids), [['e2'], ['e4']]);
  assert.ok(calls.every(c => c.continuation_window_ms === 60000));
  assert.ok(maxActive <= 2, `at most two high reviews at once (saw ${maxActive})`);
  assert.equal(r.residue_waiting, 3, 'e1, e3, e5 are not called and keep the page open');
  assert.deepEqual(r.long_step, { items: 2, skipped_waiting: 3 });
});

test('long step without an open continuation on this page: the page runs as an ordinary step', async () => {
  reset(['other']);
  const r: any = await B.enqueueExpressionAiFallbackEnrichment(JOB, 0, 15, 60000);
  assert.equal(calls.length, 2);   // parts of three: [e1 e2 e3] [e4 e5]
  assert.ok(calls.every(c => c.continuation_window_ms === undefined));
  assert.equal(r.long_step, undefined);
});

test('ordinary step: parts of three, no window, as before', async () => {
  reset(['e2']);
  const r: any = await B.enqueueExpressionAiFallbackEnrichment(JOB, 0, 15, null);
  assert.deepEqual(calls.map(c => c.expression_ids), [['e1', 'e2', 'e3'], ['e4', 'e5']]);
  assert.ok(calls.every(c => c.continuation_window_ms === undefined));
  assert.equal(r.long_step, undefined);
});

test('splitLongStep: at most two, the rest waits; none open -> nothing long', () => {
  const s = B.splitLongStep(items, new Set(['e1', 'e3', 'e4']));
  assert.deepEqual(s.longItems.map(i => i.expression_id), ['e1', 'e3']);
  assert.deepEqual(s.waitingForOrdinary.map(i => i.expression_id), ['e2', 'e4', 'e5']);
  assert.deepEqual(B.splitLongStep(items, new Set()), { longItems: [], waitingForOrdinary: [] });
});
