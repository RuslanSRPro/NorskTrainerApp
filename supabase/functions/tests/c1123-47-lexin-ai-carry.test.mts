// C-1123-47: an unchanged Lexin sentence keeps its AI translation when Lexin rewrites the card's examples
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { carryLexinAiTranslations } from '../_shared/lexin-ai-translation-carry.ts';

const ai = { version: 'v', translation_value: 'Він повідомив новину.', job_id: 'j1' };
const existing = [
  { language_code: 'nb', example_text: 'Han  meddelte nyheten.', translation_uk: 'Він повідомив новину.', enrichment_evidence: { ai_translation: ai } },
  { language_code: 'nb', example_text: 'Lexin har par.', translation_uk: 'Лексін має пару.', enrichment_evidence: {} },
  { language_code: 'nb', example_text: 'Avvist setning.', translation_uk: null, enrichment_evidence: { ai_translation_rejected: { reason: 'x' } } },
];

test('unchanged sentence (case / spaces ignored) keeps the AI translation and its record', () => {
  const rows = [{ language_code: 'nb', example_text: 'han meddelte nyheten.', translation_uk: null, enrichment_evidence: { source: { a: 1 } } }];
  const r = carryLexinAiTranslations(rows, existing, 'T');
  assert.equal(r.carried, 1);
  assert.equal(r.rows[0].translation_uk, 'Він повідомив новину.');
  assert.deepEqual((r.rows[0].enrichment_evidence as any).source, { a: 1 });
  assert.equal((r.rows[0].enrichment_evidence as any).ai_translation.job_id, 'j1');
  assert.equal((r.rows[0].enrichment_evidence as any).ai_translation.carried_over_at, 'T');
});

test("Lexin's own pair wins; a changed sentence, a non-AI translation and a rejection are not carried", () => {
  const rows = [
    { language_code: 'nb', example_text: 'Han meddelte nyheten.', translation_uk: 'Пара з Lexin.' },
    { language_code: 'nb', example_text: 'Han meddelte noe annet.', translation_uk: null },
    { language_code: 'nb', example_text: 'Lexin har par.', translation_uk: null },
    { language_code: 'nb', example_text: 'Avvist setning.', translation_uk: null },
    { language_code: 'en', example_text: 'Han meddelte nyheten.', translation_uk: null },
  ];
  const r = carryLexinAiTranslations(rows, existing, 'T');
  assert.equal(r.carried, 0);
  assert.equal(r.rows[0].translation_uk, 'Пара з Lexin.');
  assert.deepEqual(r.rows.slice(1).map((x) => x.translation_uk), [null, null, null, null]);
});
