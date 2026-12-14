import assert from 'node:assert/strict';
import test from 'node:test';
import { generationInputs } from '../ai-enrichment-worker/index.ts';
import { applyRetainedRetryTranslation, retainedRetryTranslation } from '../ai-enrichment-worker/translation-review-policy.ts';

const missing = ['translation_ua', 'translation_en', 'example'];
const context = { senses: [{ ref: 'A' }, { ref: 'B' }] };
const selectedContext = JSON.stringify(context);
const answer = { translation_ua: ['уважно слухати'], translation_en: ['listen attentively'], sense_refs: ['A'] };

function refusal(uk: boolean, en: boolean) {
  return {
    status: 'rejected',
    approved_proposal: { context, missing, answer },
    checks: { translation_pairs: [
      { index: 0, sense_ref: 'A', uk_supported: uk, uk_well_formed: uk, en_supported: en, same_sense: false },
    ] },
  };
}

test('either language can be retained in the draft for the same sense', () => {
  for (const uk of [true, false]) {
    const field = uk ? 'translation_ua' : 'translation_en';
    const other = uk ? 'translation_en' : 'translation_ua';
    const candidate = { kind: 'expression', lemma: 'example', selectedContext, qualityDiagnostic: refusal(uk, !uk) };
    const item = { candidate, missing } as Parameters<typeof generationInputs>[0][number];
    assert.equal(generationInputs([item], 0)[0].retained_retry_translation, undefined);
    const retained = generationInputs([item], 1)[0].retained_retry_translation;
    assert.deepEqual(retained, { field, value: answer[field][0], senseRef: 'A' });
    const fresh = { ...answer, [field]: ['changed'], [other]: ['repaired'], example_nb: 'Fresh sentence.' };
    assert.deepEqual(applyRetainedRetryTranslation(fresh, retained), { ...fresh, [field]: answer[field] });
    const newSense = { ...fresh, sense_refs: ['B'] };
    assert.equal(applyRetainedRetryTranslation(newSense, retained), newSense);
  }
});

test('retention requires matching evidence for a single pair and one independently passing language', () => {
  const good = refusal(false, true);
  assert.equal(retainedRetryTranslation(JSON.stringify({ ...context, usage: 'changed' }), missing, good), null);
  assert.equal(retainedRetryTranslation(selectedContext, ['translation_en'], good), null);
  for (const diagnostic of [
    refusal(false, false), refusal(true, true),
    { ...good, checks: { translation_pairs: [null] } },
    { ...good, checks: { translation_pairs: [{ ...good.checks.translation_pairs[0], sense_ref: 'B' }] } },
    { ...good, approved_proposal: { ...good.approved_proposal,
      answer: { ...answer, sense_refs: ['A', 'B'], translation_en: ['first', 'second'] } } },
  ]) {
    assert.equal(retainedRetryTranslation(selectedContext, missing, diagnostic), null);
  }
});
