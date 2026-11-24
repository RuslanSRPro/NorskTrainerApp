// C-1123-16: why a highlight stays pending is kept with the example (diagnostics only; decisions unchanged).
import test from 'node:test';
import assert from 'node:assert/strict';
import { highlightReview, reviewedHighlights, storedHighlightRanges } from '../_shared/example-highlights.ts';
const answer = { example_nb: 'Han kjente etter om det gjorde vondt.', example_translation_ua: 'Він відчував, чи болить.',
  example_highlights_nb: ['kjente etter'], example_highlights_uk: ['відчував'] };
test('model rejection: status/reason as before, diagnostic says model_review with its reason', () => {
  const h: any = highlightReview(answer, false, { model_verdict: false, model_reason: 'UK highlight misses чи' });
  assert.equal(h.status, 'pending'); assert.equal(h.reason, 'review_rejected');
  assert.equal(h.diagnostic.source, 'model_review'); assert.equal(h.diagnostic.model_verdict, false);
  assert.equal(h.diagnostic.model_reason, 'UK highlight misses чи');
  assert.deepEqual(h.diagnostic.proposed_nb, ['kjente etter']);
});
test('code check rejection is named as code_check', () => {
  const h: any = highlightReview(answer, false, { code_error: 'target_words_or_slots_mismatch', model_verdict: true });
  assert.equal(h.diagnostic.source, 'code_check'); assert.equal(h.diagnostic.code_error, 'target_words_or_slots_mismatch');
});
test('invalid fragments are named as fragments', () => {
  const h: any = highlightReview({ ...answer, example_highlights_nb: ['kjenne etter'] }, true);
  assert.equal(h.status, 'pending'); assert.equal(h.reason, 'invalid_fragments');
  assert.equal(h.diagnostic.source, 'fragments'); assert.ok(h.diagnostic.fragment_error);
});
test('accepted highlights carry no diagnostic (unchanged)', () => {
  const h: any = highlightReview(answer, true);
  assert.equal(h.status, 'accepted'); assert.equal(h.diagnostic, undefined);
});
test('stored pending highlights keep pending_reason incl. repair; still version 0 and not rendered', () => {
  const hr: any = highlightReview(answer, false, { model_verdict: false, model_reason: 'x' });
  const review = { status: 'accepted', highlight_review: { ...hr, repair: { model: { decision: 'accepted', highlight: { status: 'pending' } } } },
    approved_proposal: { answer } };
  const stored: any = reviewedHighlights(review, answer.example_nb, answer.example_translation_ua);
  assert.equal(stored.version, 0); assert.equal(stored.status, 'pending');
  assert.equal(stored.pending_reason.source, 'model_review'); assert.equal(stored.pending_reason.reason, 'review_rejected');
  assert.ok(stored.pending_reason.repair.model);
  assert.equal(storedHighlightRanges(answer.example_nb, { review, example_highlights: stored }, 'nb'), null);
});
