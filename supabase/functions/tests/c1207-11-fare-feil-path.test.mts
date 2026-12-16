// C-1207-11 (decided 08.12.2026): the path of «fare feil» from the database row to the context the review and the
// generation get. The row below is what d10_naob_current_glosses_v1 returned in the model of query 1057 AFTER
// d10_naob_lift_found_elsewhere_v1 (tested in SQL on a model of that state); before the lift the function returned no row.
// Run: node --experimental-transform-types --test supabase/functions/tests/c1207-11-fare-feil-path.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext } from '../ai-enrichment-worker/expression-quality.ts';
import { basisLostOf, contextHasBasis, retireReasonOf } from '../ai-enrichment-worker/retire-policy.ts';

const lifted = { naob_slug: 'fare_2', anchor_id: '58063553', expression_lemma: 'fare feil', gloss_type: 'direct',
  gloss_text: 'komme på avveie (i religiøs henseende); avvike fra den rette tro; jf. fare vill',
  context_label: null, reference_slug: null, reference_anchor_id: null };
const row = (glosses: unknown[]) => ({ id: '7a1081ef-f2fd-4ac1-b409-bb8d4312d319', lemma: 'fare feil',
  verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: false } },
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [] }, naob_reference_glosses: glosses });
// C-1207-12: the context the old translation was approved with (07.12): the same NAOB node, then under fare_1
// C-1207-13: the NAOB identity of today's current publication (d10_naob_basis_identity_v1): the node is native and belongs
// to the article; the old identity was not recorded -> the content path (same node, same explanation)
const facts = { 'cur|fare_1': { identity: { headword: 'fare', pos_bases: ['verb'], anchors: ['58063553'] }, native_anchors: ['58063553'], sha: 'x' },
  'cur|fare_2': { identity: { headword: 'fare', pos_bases: ['verb'], anchors: ['58063553'] }, native_anchors: ['58063553'], sha: 'y' } };
const oldRows = [{ evidence: { review: { approved_proposal: { context: JSON.parse(expressionContext(row([{ ...lifted, naob_slug: 'fare_1' }]))) } } } }];

test('before the lift: no explanation reaches the context (the empty basis of 08.12)', () => {
  const ctx = expressionContext(row([]));
  assert.equal(contextHasBasis(ctx), false);
  assert.equal(basisLostOf({ selectedContext: ctx }, oldRows), true);
});

test('after the lift: NAOB\'s own explanation of the expression is the basis again', () => {
  const ctx = expressionContext(row([lifted]));
  const parsed = JSON.parse(ctx);
  assert.deepEqual(parsed.definitions, ['komme på avveie (i religiøs henseende); avvike fra den rette tro']);   // C-1216-10: without «jf. fare vill»
  assert.equal(contextHasBasis(ctx), true);
  assert.equal(basisLostOf({ selectedContext: ctx }, oldRows, facts), false);
});

test('with the basis back, the old content is not shielded by the basis rule (ordinary rules apply)', () => {
  const ctx = expressionContext(row([lifted]));
  const candidate = { kind: 'expression', selectedContext: ctx, basisFacts: facts, g7Old: { rows: oldRows, code: 'AI_POS_SENSE_REVIEW_REJECTED' },
    qualityDiagnostic: { sense_diagnostic: { refusal: { code: 'NOT_A_FIXED_EXPRESSION' } } } };
  assert.equal(retireReasonOf(candidate, 'AI_NO_TRANSLATION_RETURNED'), 'NOT_A_FIXED_EXPRESSION');
});
