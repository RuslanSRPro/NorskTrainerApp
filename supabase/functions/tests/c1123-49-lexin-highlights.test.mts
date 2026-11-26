// C-1123-49: reviewed highlights of an AI-translated Lexin sentence (enrichment_evidence.ai_translation) are read
// with the same text and approval checks as the highlights of an AI example (top level)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { highlightEvidence, reviewedHighlights, storedHighlightRanges } from '../_shared/example-highlights.ts';

const answer = { example_nb: 'Han meddelte nyheten.', example_translation_ua: 'Він повідомив новину.',
  example_highlights_nb: ['meddelte'], example_highlights_uk: ['повідомив'] };
const review = { status: 'accepted', approved_proposal: { answer } };
const h = reviewedHighlights(review, answer.example_nb, answer.example_translation_ua);

test('Lexin sentence translated by AI: the highlight inside ai_translation is used (nb and uk)', () => {
  const evidence = { source: { lexin: true }, ai_translation: { version: 'v1', example_highlights: h, review } };
  assert.ok(highlightEvidence(evidence));
  assert.deepEqual(storedHighlightRanges(answer.example_nb, evidence, 'nb'), [{ start: 4, end: 12 }]);
  assert.equal(storedHighlightRanges(answer.example_translation_ua, evidence, 'uk')?.length, 1);
});

test('same checks: another text or a not accepted review is not coloured; the top level still wins', () => {
  const evidence = { ai_translation: { example_highlights: h, review } };
  assert.equal(storedHighlightRanges('Han meddelte noe annet.', evidence, 'nb'), null);
  assert.equal(storedHighlightRanges(answer.example_nb, { ai_translation: { example_highlights: h, review: { ...review, status: 'rejected' } } }, 'nb'), null);
  assert.equal(highlightEvidence({ ai_translation: { example_highlights: h } }), null);
  const top = { example_highlights: h, review, ai_translation: { example_highlights: null } };
  assert.equal(highlightEvidence(top), top);
  assert.equal(highlightEvidence({}), null);
});
