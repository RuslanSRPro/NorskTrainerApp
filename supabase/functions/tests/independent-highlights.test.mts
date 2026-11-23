import test from 'node:test';
import assert from 'node:assert/strict';
import { highlightReview, reviewedHighlights, storedHighlightRanges } from '../_shared/example-highlights.ts';
import { expressionReviewDecision } from '../ai-enrichment-worker/expression-ai.ts';
import { applyHighlightRepair } from '../ai-enrichment-worker/highlight-repair.ts';
const answer = { example_nb: 'Jeg grep feil.', example_translation_ua: 'Я помилився.',
  example_highlights_nb: ['missing'], example_highlights_uk: ['помилився'] };
test('approved texts survive invalid highlight syntax as explicitly pending', () => {
 const h = highlightReview(answer, false);
 assert.equal(h.status, 'pending');
 const review = { status: 'accepted', highlight_review: h, approved_proposal: { answer } };
 const stored = reviewedHighlights(review, answer.example_nb, answer.example_translation_ua);
 assert.equal(stored.version, 0);
 assert.equal(stored.nb.text, answer.example_nb);
 assert.equal(storedHighlightRanges(answer.example_nb, { review, example_highlights: stored }, 'nb'), null);
 assert.throws(() => reviewedHighlights(review, 'another example', answer.example_translation_ua), /TEXT_CHANGED/);
});
test('semantic expression approval is independent of highlight rejection', () => {
 const v = { lemma: 'gripe feil', reason: 'Highlights incomplete.', meaning_uk: true, meaning_en: true,
 natural_uk: true, example_sense: true, example_translation: true, highlights: false };
 assert.equal(expressionReviewDecision([v], { lemma: v.lemma, missing: ['example'] }), null);
 assert.equal(expressionReviewDecision([{ ...v, example_translation: false }],
 { lemma: v.lemma, missing: ['example'] }), 'AI_EXAMPLE_REVIEW_REJECTED');
 assert.equal(expressionReviewDecision([{ ...v, meaning_uk: false, translation_reason: 'Wrong meaning' }],
 { lemma: v.lemma, missing: ['translation_ua','example'] }), 'AI_POS_SENSE_REVIEW_REJECTED');
 assert.equal(expressionReviewDecision([{ ...v, meaning_uk: false, translation_reason: 'Unrequested equivalent' }],
 { lemma: v.lemma, missing: ['example'] }), null);
});
test('repair changes only fragments, text and translations remain fixed', () => {
 const a = { ...answer, translation_ua: ['помилятися'] };
 const fixed = applyHighlightRepair(a, { example_highlights_nb: ['grep feil'], example_highlights_uk: ['помилився'],
 example_nb: 'forged sentence' });
 assert.equal(fixed.example_nb, a.example_nb);
 assert.deepEqual(fixed.translation_ua, a.translation_ua);
 assert.equal(highlightReview(fixed, true).status, 'accepted');
});
