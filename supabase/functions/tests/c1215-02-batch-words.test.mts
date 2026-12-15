// C-1215-02: the word chain of job-enrichment-batch-worker (enqueueAiFallbackEnrichment) with the answers the worker now
// gives: a technical deferral spends one attempt and returns, a wait spends none, the neighbours are finished, and the
// kept verdicts of finished words are closed after the page (as the expression chain does).
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1215-02-batch-words.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
const JOB = '33333333-3333-3333-3333-333333333333';
const ids = ['w1', 'w2', 'w3', 'w4'];
const items = ids.map((w, i) => ({ id: `i${i + 1}`, lexeme_id: w, normalized_lemma: w, surface_form: w, match_type: 'token', result_summary: {} }));
let log: Array<{ name: string; item?: string; status?: string; error?: string }> = [];
let reconcileFails = false;
const ok = (data: unknown) => Promise.resolve({ data, error: null });
const rpc = (name: string, a: any) => {
  switch (name) {
    case 'd10_same_card_primary_items_v1': return ok(a.p_item_ids.map((x: string) => ({ item_id: x, primary_item_id: x })));
    case 'd10_enrichment_residue_attempts_v1': return ok([]);
    case 'd10_claim_enrichment_budget_v1': return ok(a.p_item_ids.map((x: string) => ({ item_id: x, started_at: 't' })));
    case 'd10_record_enrichment_outcome_v1': log.push({ name: 'outcome', item: a.p_item_id, status: a.p_status, error: a.p_error }); return ok(null);
    case 'd10_record_enrichment_wait_v1': log.push({ name: 'wait', item: a.p_item_id, status: a.p_kind }); return ok({ status: 'retry', wait_count: 1 });
    case 'd10_enrichment_residue_summary_v1': return ok({ ok: true, waiting: 2, failed: 0 });
    case 'd10_ai_review_continuation_reconcile_v1': log.push({ name: 'reconcile', item: a.p_job_id });
      return Promise.resolve(reconcileFails ? { data: null, error: { message: 'x' } } : { data: 0, error: null });
    default: return ok(null);
  }
};
const q: any = {}; for (const m of ['select', 'eq', 'in', 'is', 'order', 'limit', 'range', 'not', 'or']) q[m] = () => q;
q.maybeSingle = () => ok(null); q.single = q.maybeSingle;
q.then = (r: any, j: any) => Promise.resolve({ data: items, error: null, count: items.length }).then(r, j);
(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://fake.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 's' } as Record<string, string>)[k];
(globalThis as any).__fakeSupabase = { from: () => q, rpc };
const DEFERRED = 'AI_REVIEW_DEFERRED: error review failed: Error: AI_POS_SENSE_REVIEW_HTTP_503 (temporarily unavailable)';
(globalThis as any).fetch = async () => new Response(JSON.stringify({ ok: true, processed: [{ id: 'w3', skipped: true }, { id: 'w4', skipped: true }],
  errors: [{ kind: 'lexeme', id: 'w1', error: DEFERRED }, { kind: 'lexeme', id: 'w2', error: 'AI_REVIEW_DEFERRED: claimed another call; retry_after_s=20' }] }));
const B = await import('../job-enrichment-batch-worker/index.ts');

test('words: a technical deferral is a retry with its reason, a claimed one is a wait, the neighbours are done, then reconcile', async () => {
  log = []; const r: any = await B.enqueueAiFallbackEnrichment(JOB, 0, 15);
  const by = (i: string) => log.filter((x) => x.item === i);
  assert.deepEqual(by('i1').map((x) => [x.name, x.status]), [['outcome', 'retry']]); assert.match(by('i1')[0].error!, /HTTP_503/);
  assert.deepEqual(by('i2').map((x) => [x.name, x.status]), [['wait', 'claimed']]);
  assert.deepEqual(['i3', 'i4'].map((i) => by(i)[0].status), ['done', 'done']);
  assert.deepEqual(log.at(-1), { name: 'reconcile', item: JOB }, 'after every outcome of the page is written');
  assert.equal(r.failed, 2);
});
test('words: a failed reconcile does not fail the page', async () => {
  reconcileFails = true; log = []; const r: any = await B.enqueueAiFallbackEnrichment(JOB, 0, 15); reconcileFails = false;
  assert.equal(r.successful, 2);
});
