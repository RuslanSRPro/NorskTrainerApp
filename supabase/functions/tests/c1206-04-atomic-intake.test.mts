// C-1206-04 (D74): the intake rows (one transaction) keep the per-item fields of the old insertItems; temporary errors
// of the intake are retried; the request key is a short safe token.
// node --experimental-transform-types --test supabase/functions/tests/c1206-04-atomic-intake.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { buildIntakeRows, requestKeyOf } from '../analyze-text/intake-rows.ts';
import { withTransientRetry, isTransientDbError, withRetryBudget } from '../_shared/transient-retry.ts';

const word = { raw_input: 'glimt', normalized_input: 'glimt', normalized_lemma: 'glimt', surface_form: 'glimt', pos: 'noun',
  match_type: 'token', token_start: 0, token_end: 0, resolved: { lexeme_id: 'L1', lemma: 'glimt', pos: 'noun', form_type: 'lemma' } };
const expr = { raw_input: 'ta det med ro', normalized_input: 'ta det med ro', normalized_lemma: 'ta det med ro',
  surface_form: 'ta det med ro', pos: null, match_type: 'expression', expression_id: 'E1', token_start: 1, token_end: 4,
  match_strategy: 'candidate_generator' };
const probe = { raw_input: 'bar', normalized_lemma: 'bar', surface_form: 'bar', match_type: 'token',
  match_strategy: 'surface_as_lemma_probe', token_start: 5, token_end: 5 };

test('word / expression: source checks, query and resolved fields as before; probe: own stage, no checks', () => {
  const { rows, counters } = buildIntakeRows([word, expr, probe], 'v17', 'surface_as_lemma_probe', 'surface_probe');
  assert.equal(rows.length, 3);
  assert.deepEqual([rows[0].source_checks, rows[0].check_query, rows[0].check_lexeme_id, rows[0].lexeme_id, rows[0].current_stage],
    [true, 'glimt', 'L1', null, 'source_checks']);
  assert.equal(rows[0].result_summary.resolved_lemma, 'glimt');
  assert.deepEqual([rows[1].source_checks, rows[1].check_query, rows[1].expression_id], [true, 'ta det med ro', 'E1']);
  assert.deepEqual([rows[2].source_checks, rows[2].current_stage, rows[2].pos], [false, 'surface_probe', null]);
  assert.deepEqual(counters, { expressionItems: 1, tokenItems: 2, lexeme360NetworkItems: 0, generatedExpressionCandidates: 1,
    skippedAlreadyVerified: 0, homonymRechecksForced: 0, surfaceProbeItems: 1 });
});

test('skip path (already verified): done at semantic_audit, no checks, enrichment queue entry', () => {
  const { rows, counters } = buildIntakeRows([{ ...word, skip_source_checks: true }], 'v17', 'p', 's');
  assert.deepEqual([rows[0].status, rows[0].current_stage, rows[0].source_checks, rows[0].lexeme_id, rows[0].enqueue_kind, rows[0].enqueue_id],
    ['done', 'semantic_audit', false, 'L1', 'lexeme', 'L1']);
  assert.equal(rows[0].result_summary.promotion_status, 'already_verified_skip');
  assert.equal(counters.skippedAlreadyVerified, 1);
});

test('request key: safe token only', () => {
  assert.equal(requestKeyOf('ab12_CD-34xy'), 'ab12_CD-34xy');
  assert.equal(requestKeyOf('short'), null);
  assert.equal(requestKeyOf("x'; drop table"), null);
  assert.equal(requestKeyOf(undefined), null);
});

test('temporary error retried, then success', async () => {
  let n = 0;
  const r = await withTransientRetry(async () => (++n < 3 ? { error: { message: 'fetch failed' } } : { error: null, data: 1 }), [1, 1]);
  assert.equal(n, 3); assert.equal((r as any).data, 1);
});

test('an error of the data itself is not retried; a thrown network error is', async () => {
  let n = 0;
  const r = await withTransientRetry(async () => { n++; return { error: { code: '22P02', message: 'invalid uuid' } }; }, [1, 1]);
  assert.equal(n, 1); assert.equal(r.error.code, '22P02');
  assert.equal(isTransientDbError({ code: '57014' }), true);
  let m = 0;
  await assert.rejects(withTransientRetry(async () => { m++; throw new Error('error sending request'); }, [1, 1]));
  assert.equal(m, 3);
});

test('own exception (P0001, e.g. D10_REQUEST_KEY_CONFLICT) and permission (42501) are not retried', async () => {
  for (const code of ['P0001', '42501', 'PGRST202']) {
    let n = 0;
    await withTransientRetry(async () => { n++; return { error: { code } }; }, [1, 1]);
    assert.equal(n, 1, code);
  }
});

test('the retries of one request share a time budget; a new request has its own', async () => {
  let n = 0;
  await withRetryBudget(5, async () => {
    // first call: two retries of 2 ms fit (4 of 5 ms); second call: no budget left -> answered at once
    await withTransientRetry(async () => { n++; return { error: { message: 'timeout' } }; }, [2, 2]);
    assert.equal(n, 3);
    await withTransientRetry(async () => { n++; return { error: { message: 'timeout' } }; }, [2, 2]);
    assert.equal(n, 4);
  });
  let m = 0;
  await withRetryBudget(5, async () => { await withTransientRetry(async () => { m++; return { error: { message: 'x' } }; }, [2, 2]); });
  assert.equal(m, 3);
});
