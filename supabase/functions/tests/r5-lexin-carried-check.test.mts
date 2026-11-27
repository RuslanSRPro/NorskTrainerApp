// R5 (27.11.2026): a carried AI translation of a Lexin sentence is a candidate, checked by what its review saw.
// node --experimental-strip-types --test supabase/functions/tests/r5-lexin-carried-check.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { carryLexinAiTranslations, carriedTranslationState, canonicalJson, withCardTranslation, recheckAnswer,
  LEXIN_AI_TRANSLATION_VERSION as V } from '../_shared/lexin-ai-translation-carry.ts';

const base = JSON.stringify({ dictionary: 'bm', article_id: '7', lemma: 'bry', pos: 'verb', definitions: ['uroe'],
  examples: ['Ikke bry deg om det.'], translation_constraints: [] });
const ctx = (uk: string | null) => withCardTranslation(base, uk, uk ? 'bother' : null);
const carried = (reviewContext: string | null, extra: Record<string, unknown> = {}) => ({ ai_translation: { version: V,
  carried_over_at: '2026-11-27T10:00:00Z', translation_value: 'Не зважай на це.',
  review: reviewContext ? { approved_proposal: { context: JSON.parse(reviewContext), answer: { example_nb: 'Ikke bry deg om det.',
    example_translation_ua: 'Не зважай на це.', example_highlights_nb: ['bry deg'], example_highlights_uk: ['зважай'] } } } : undefined,
  ...extra } });

test('the card translation is part of the context, with the rendering rule', () => {
  const c = JSON.parse(ctx('турбувати'));
  assert.deepEqual(c.card_translation, { uk: 'турбувати', en: 'bother' });
  assert.match(c.translation_constraints.at(-1), /«турбувати»/);
  assert.equal(withCardTranslation(base, null, null), base);   // no card translation: context unchanged
});
test('same review context (keys in another order) -> nothing to review again', () => {
  const reordered = JSON.stringify(Object.fromEntries(Object.entries(JSON.parse(ctx('турбувати'))).reverse()));
  assert.equal(carriedTranslationState(carried(reordered), ctx('турбувати')), 'same_context');
  assert.equal(canonicalJson({ b: 1, a: [2, { d: 1, c: 2 }] }), canonicalJson({ a: [2, { c: 2, d: 1 }], b: 1 }));
});
test('the card translation changed (R2) or the review saw no card translation -> reviewed as a candidate', () => {
  assert.equal(carriedTranslationState(carried(ctx('турбувати')), ctx('перейматися')), 'context_changed');
  assert.equal(carriedTranslationState(carried(base), ctx('турбувати')), 'context_changed');   // before R5
  assert.equal(carriedTranslationState(carried(null), ctx('турбувати')), 'context_changed');   // no review record
});
test('not carried (written in this analysis, older version, no AI) -> not this check', () => {
  assert.equal(carriedTranslationState({ ai_translation: { version: V, review: {} } }, base), 'not_carried');
  assert.equal(carriedTranslationState(carried(base, { version: 'old' }), base), 'not_carried');
  assert.equal(carriedTranslationState({}, base), 'not_carried');
});
test('the candidate answer is the existing pair with its reviewed highlights', () => {
  const a = recheckAnswer('Ikke bry deg om det.', { translation_value: 'Не зважай на це.', previous: carried(base).ai_translation });
  assert.deepEqual(a, { example_nb: 'Ikke bry deg om det.', example_translation_ua: 'Не зважай на це.',
    example_highlights_nb: ['bry deg'], example_highlights_uk: ['зважай'] });
});
test('the carry drops the check of an earlier analysis (each analysis checks again)', () => {
  const prev = [{ language_code: 'nb', example_text: 'Ikke bry deg om det.', translation_uk: 'Не зважай на це.',
    enrichment_evidence: carried(base, { carry_check: { status: 'same_context' } }) }];
  const out = carryLexinAiTranslations([{ language_code: 'nb', example_text: 'Ikke bry deg om det.', translation_uk: null,
    enrichment_evidence: {} }], prev, 'NOW');
  const ai: any = out.rows[0].enrichment_evidence!.ai_translation;
  assert.equal(out.carried, 1); assert.equal(ai.carry_check, undefined); assert.equal(ai.carried_over_at, 'NOW');
});
test('run twice: after a re-review under today\'s context the next analysis finds the same context', () => {
  const today = ctx('турбувати');
  const reviewed = carried(today);   // what step 12 writes after the accepted re-review (review of today's context)
  assert.equal(carriedTranslationState(reviewed, today), 'same_context');
});
