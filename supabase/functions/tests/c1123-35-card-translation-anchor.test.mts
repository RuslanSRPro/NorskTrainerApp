// C-1123-35: the example follows the card's own translation
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pickCardTranslation, withCardTranslation } from '../ai-enrichment-worker/card-translation-anchor.ts';

test('the card translation: Lexin before AI, AI marked unconfirmed is skipped, sense kept', () => {
  const rows = [
    { language_code: 'uk', translation: 'напружувати', source: 'ai_fallback', translation_type: 'primary', enrichment_evidence: { sense_ref: 's2' } },
    { language_code: 'uk', translation: 'турбувати', source: 'lexin', translation_type: 'primary', enrichment_evidence: { sense_ref: 's1' } },
    { language_code: 'uk', translation: 'непокоїти', source: 'lexin', translation_type: 'primary', enrichment_evidence: { g7_unconfirmed: {} } },
    { language_code: 'en', translation: 'bother', source: 'ai_fallback', translation_type: 'primary' },
    { language_code: 'uk', translation: 'турбота', source: 'lexin', translation_type: 'secondary' },
  ];
  assert.deepEqual(pickCardTranslation(rows), { uk: 'турбувати', en: 'bother', senseRef: 's1' });
  assert.equal(pickCardTranslation([{ language_code: 'en', translation: 'x', translation_type: 'primary' }]), null);
});

test('the review answer of an example-only item carries the card translation', () => {
  const p = { candidate: { keptTranslation: { uk: ['турбувати'], en: ['bother'], senseRefs: ['s1'] } }, missing: ['example'] };
  const out = withCardTranslation({ example_nb: 'Jeg vil ikke bry deg.', example_translation_ua: 'Я не хочу тебе турбувати.' }, p);
  assert.equal(out.kept_translation, true);
  assert.deepEqual(out.translation_ua, ['турбувати']);
  assert.deepEqual(out.translation_en, ['bother']);
  assert.deepEqual(out.sense_refs, ['s1']);
  assert.equal(out.example_nb, 'Jeg vil ikke bry deg.');
});

test('a requested translation is never replaced; no anchor -> answer unchanged', () => {
  const kept = { keptTranslation: { uk: ['турбувати'], en: [], senseRefs: ['s1'] } };
  const en = withCardTranslation({ example_nb: 'x', translation_en: ['bother'] }, { candidate: kept, missing: ['example', 'translation_en'] });
  assert.deepEqual(en.translation_en, ['bother']);
  assert.equal(en.sense_refs, undefined);
  const a = { example_nb: 'x' };
  assert.equal(withCardTranslation(a, { candidate: kept, missing: ['example', 'translation_ua'] }), a);
  assert.equal(withCardTranslation(a, { candidate: {}, missing: ['example'] }), a);
});
