// C-1207-11 (decided 08.12.2026): «fare feil» lost its translation because NAOB's explanation was hidden by an obsolete mark:
// the reviewer and the generator got an EMPTY basis, refused the old translation, and the card was retired.
// An old translation approved with a meaning basis is never retired while today's context has none.
// Run: node --experimental-transform-types --test supabase/functions/tests/c1207-11-basis-lost.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisLostOf, contextHasBasis, evidenceHadBasis, retireReasonOf, G7_DOUBLE_REFUSAL }
  from '../ai-enrichment-worker/retire-policy.ts';

// C-1207-12: the old context names its source (as expressionContext writes it): NAOB node 58063553
const naobSource = { provider: 'NAOB', slug: 'fare_1', anchor_id: '58063553', context: null };
const oldRows = [{ evidence: { review: { approved_proposal: { context: { basis: 'expression',
  definitions: ['komme på avveie (i religiøs henseende); avvike fra den rette tro'], sources: [naobSource] } } } } }];
const noBasisContext = JSON.stringify({ basis: 'none', definitions: [], senses: [] });
const basisContext = JSON.stringify({ basis: 'expression', definitions: ['komme på avveie (i religiøs henseende); avvike fra den rette tro'], senses: [], sources: [naobSource] });
// C-1207-13: the NAOB identity of today's current publication (d10_naob_basis_identity_v1): the node is native and belongs
// to the article; the old identity was not recorded -> the content path (same node, same explanation)
const facts = { 'cur|fare_1': { identity: { headword: 'fare', pos_bases: ['verb'], anchors: ['58063553'] }, native_anchors: ['58063553'], sha: 'x' },
  'cur|fare_2': { identity: { headword: 'fare', pos_bases: ['verb'], anchors: ['58063553'] }, native_anchors: ['58063553'], sha: 'y' } };

const sensesContext = JSON.stringify({ basis: 'expression', definitions: [], senses: [{ ref: 'ordbokene:1:a', definition: 'x' }] });

test('contextHasBasis: explanations or senses count, an empty context does not', () => {
  assert.equal(contextHasBasis(basisContext), true);
  assert.equal(contextHasBasis(sensesContext), true);
  assert.equal(contextHasBasis(noBasisContext), false);
  assert.equal(contextHasBasis('not json'), false);
  assert.equal(contextHasBasis(null), false);
  assert.equal(contextHasBasis(JSON.stringify({ definitions: ['  '] })), false);
});

test('evidenceHadBasis reads the approved proposal context or the review source', () => {
  assert.equal(evidenceHadBasis(oldRows[0].evidence), true);
  assert.equal(evidenceHadBasis({ review: { source: { definitions: ['x'] } } }), true);
  assert.equal(evidenceHadBasis({ review: { approved_proposal: { context: { definitions: [] } } } }), false);
  assert.equal(evidenceHadBasis({}), false);
  assert.equal(evidenceHadBasis(null), false);
});

test('basis lost: old content had a basis, today none', () => {
  assert.equal(basisLostOf({ selectedContext: noBasisContext }, oldRows), true);
  assert.equal(basisLostOf({ selectedContext: basisContext }, oldRows, facts), false);
  assert.equal(basisLostOf({ selectedContext: noBasisContext }, [{ evidence: {} }]), false);   // never had a basis: ordinary rules
});

test('fare feil: a confirmed refusal of the generator without a basis does not retire the old content', () => {
  const candidate = { kind: 'expression', selectedContext: noBasisContext, g7Old: { rows: oldRows, code: 'AI_POS_SENSE_REVIEW_REJECTED' },
    qualityDiagnostic: { sense_diagnostic: { refusal: { code: 'NOT_A_FIXED_EXPRESSION' } } } };
  assert.equal(retireReasonOf(candidate, 'AI_NO_TRANSLATION_RETURNED'), null);
});

test('ordinary rules are unchanged: a refusal WITH a basis retires, the double refusal retires', () => {
  const withBasis = { kind: 'expression', selectedContext: basisContext, basisFacts: facts, g7Old: { rows: oldRows, code: 'AI_POS_SENSE_REVIEW_REJECTED' },
    qualityDiagnostic: { sense_diagnostic: { refusal: { code: 'NOT_A_FIXED_EXPRESSION' } } } };
  assert.equal(retireReasonOf(withBasis, 'AI_NO_TRANSLATION_RETURNED'), 'NOT_A_FIXED_EXPRESSION');
  const doubleRefusal = { kind: 'expression', selectedContext: basisContext, basisFacts: facts, g7Old: { rows: oldRows, code: 'AI_POS_SENSE_REVIEW_REJECTED' } };
  assert.equal(retireReasonOf(doubleRefusal, 'AI_POS_SENSE_REVIEW_REJECTED'), G7_DOUBLE_REFUSAL);
  // a card that never had a basis keeps today's behaviour even with an empty context
  const never = { kind: 'expression', selectedContext: noBasisContext, g7Old: { rows: [{ evidence: {} }], code: 'AI_POS_SENSE_REVIEW_REJECTED' } };
  assert.equal(retireReasonOf(never, 'AI_POS_SENSE_REVIEW_REJECTED'), G7_DOUBLE_REFUSAL);
});

test('a word without a G7 old record is untouched by the basis rule', () => {
  assert.equal(retireReasonOf({ kind: 'lexeme', selectedContext: noBasisContext,
    qualityDiagnostic: { sense_diagnostic: { refusal: { code: 'NO_OWN_MEANING_FOR_POS' } } } }, 'x'), 'NO_OWN_MEANING_FOR_POS');
});
