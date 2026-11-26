// C-1123-48: the example is anchored to the translation the card SHOWS (d10_card_translation_basis_v1), not to a
// local pick by source / length / rank
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cardTranslationFromBasis, pickCardTranslation } from '../ai-enrichment-worker/card-translation-anchor.ts';

test('basis rows: the shown uk / en translation with its sense ref', () => {
  const t = cardTranslationFromBasis([
    { language_code: 'en', value: 'bother', sense_ref: null },
    { language_code: 'uk', value: 'турбувати', sense_ref: 'lexin:1' },
  ]);
  assert.deepEqual(t, { uk: 'турбувати', en: 'bother', senseRef: 'lexin:1' });
  assert.equal(cardTranslationFromBasis([{ language_code: 'en', value: 'bother' }]), null);
  assert.equal(cardTranslationFromBasis([]), null);
});

test('the old local pick prefers the longer translation of another sense - why cards use the basis now', () => {
  const rows = [
    { translation_type: 'primary', language_code: 'uk', source: 'lexin', translation: 'турбувати', translation_rank: 1 },
    { translation_type: 'primary', language_code: 'uk', source: 'lexin', translation: 'напружувати мозок', translation_rank: 2 },
  ];
  assert.equal(pickCardTranslation(rows)?.uk, 'напружувати мозок');
  assert.equal(cardTranslationFromBasis([{ language_code: 'uk', value: 'турбувати' }])?.uk, 'турбувати');
});
