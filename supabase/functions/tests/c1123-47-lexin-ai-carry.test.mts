// C-1123-47: an unchanged Lexin sentence keeps its AI translation when Lexin rewrites the card's examples; a
// translation of an older review version is re-checked (reviewed first) instead of kept blindly
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { carryLexinAiTranslations, recheckAnswer, LEXIN_AI_TRANSLATION_VERSION } from '../_shared/lexin-ai-translation-carry.ts';

const ai = { version: LEXIN_AI_TRANSLATION_VERSION, translation_value: 'Він повідомив новину.', job_id: 'j1' };
const existing = [
  { language_code: 'nb', example_text: 'Han  meddelte nyheten.', translation_uk: 'Він повідомив новину.', enrichment_evidence: { ai_translation: ai } },
  { language_code: 'nb', example_text: 'Lexin har par.', translation_uk: 'Лексін має пару.', enrichment_evidence: {} },
  { language_code: 'nb', example_text: 'Avvist setning.', translation_uk: null, enrichment_evidence: { ai_translation_rejected: { reason: 'x' } } },
];

test('current review version: unchanged sentence (case / spaces ignored) keeps the translation and its record', () => {
  const rows = [{ language_code: 'nb', example_text: 'han meddelte nyheten.', translation_uk: null, enrichment_evidence: { source: { a: 1 } } }];
  const r = carryLexinAiTranslations(rows, existing, 'T');
  assert.equal(r.carried, 1);
  assert.equal(r.recheck, 0);
  assert.equal(r.rows[0].translation_uk, 'Він повідомив новину.');
  assert.deepEqual((r.rows[0].enrichment_evidence as any).source, { a: 1 });
  assert.equal((r.rows[0].enrichment_evidence as any).ai_translation.job_id, 'j1');
  assert.equal((r.rows[0].enrichment_evidence as any).ai_translation.carried_over_at, 'T');
});

test('older review version: not kept, queued for a re-check of the existing translation', () => {
  const old = [{ ...existing[0], enrichment_evidence: { ai_translation: { ...ai, version: 'd10_lexin_example_ai_translation_v0',
    review: { approved_proposal: { answer: { example_nb: 'Han meddelte nyheten.', example_translation_ua: 'Він повідомив новину.',
      example_highlights_nb: ['meddelte'], example_highlights_uk: ['повідомив'] } } } } } }];
  const rows = [{ language_code: 'nb', example_text: 'Han meddelte nyheten.', translation_uk: null, enrichment_evidence: {} }];
  const r = carryLexinAiTranslations(rows, old, 'T');
  assert.equal(r.carried, 0);
  assert.equal(r.recheck, 1);
  assert.equal(r.rows[0].translation_uk, null);
  const rc = (r.rows[0].enrichment_evidence as any).ai_translation_recheck;
  assert.equal(rc.translation_value, 'Він повідомив новину.');
  const answer = recheckAnswer('Han meddelte nyheten.', rc);
  assert.deepEqual(answer, { example_nb: 'Han meddelte nyheten.', example_translation_ua: 'Він повідомив новину.',
    example_highlights_nb: ['meddelte'], example_highlights_uk: ['повідомив'] });
  // other sentence in the previous proposal -> bare pair, no highlights carried
  assert.deepEqual(recheckAnswer('Annen setning.', rc)?.example_highlights_nb, []);
  assert.equal(recheckAnswer('Han meddelte nyheten.', null), null);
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
  assert.equal(r.carried + r.recheck, 0);
  assert.equal(r.rows[0].translation_uk, 'Пара з Lexin.');
  assert.deepEqual(r.rows.slice(1).map((x) => x.translation_uk), [null, null, null, null]);
});
