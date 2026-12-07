// C-1119-02: expression review split by part, gender highlights, empty-answer diagnostic line.
//   node --experimental-strip-types --test supabase/functions/tests/c1119-02.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { expressionReviewDecision } from '../ai-enrichment-worker/expression-ai.ts';
import { senseDiagnosticLine } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { applyGenderAlternatives, genderHighlights } from '../_shared/d10-example-gender.ts';
import { fragmentRanges } from '../_shared/example-highlights.ts';

const lemma = 'sitte på noens høyre hånd';
const all = { lemma, reason: 'r', meaning_uk: true, meaning_en: true, natural_uk: true,
  example_sense: true, example_translation: true, highlights: true, translation_reason: '', example_reason: '' };
const input = { lemma, missing: ['translation_ua', 'translation_en', 'example'] };

test('all checks true -> accepted', () => {
  assert.equal(expressionReviewDecision([all], input), null);
});
test('only highlights criticised, a translation flag false without a translation reason -> example rejection', () => {
  const v = { ...all, natural_uk: false, highlights: false, example_reason: 'Ukrainian highlights omit «від»' };
  assert.equal(expressionReviewDecision([v], input), 'AI_EXAMPLE_REVIEW_REJECTED');
});
test('a translation reason -> the whole answer is refused', () => {
  const v = { ...all, meaning_en: false, highlights: false, translation_reason: 'English omits the person' };
  assert.equal(expressionReviewDecision([v], input), 'AI_POS_SENSE_REVIEW_REJECTED');
});
test('translation flag false, no reason, but the example is fine -> refused (unclear verdict)', () => {
  assert.equal(expressionReviewDecision([{ ...all, meaning_uk: false }], input), 'AI_POS_SENSE_REVIEW_REJECTED');
});
test('legacy diagnostics retain meaning checks but highlights stay independent', () => {
  const { translation_reason, example_reason, ...old } = all;
  assert.equal(expressionReviewDecision([{ ...old, natural_uk: false, highlights: false }], input), 'AI_POS_SENSE_REVIEW_REJECTED');
  assert.equal(expressionReviewDecision([{ ...old, highlights: false }], input), null);
});
test('no example requested -> a failed translation is a full refusal', () => {
  const v = { ...all, natural_uk: false, highlights: false };
  assert.equal(expressionReviewDecision([v], { lemma, missing: ['translation_ua'] }), 'AI_POS_SENSE_REVIEW_REJECTED');
});
// C-1206-07 (decided 06.12.2026): still refused, but as a protocol error of the review answer, not a semantic refusal
test('two or no verdicts -> refused as a protocol error', () => {
  assert.equal(expressionReviewDecision([], input), 'AI_REVIEW_PROTOCOL_ERROR');
  assert.equal(expressionReviewDecision([all, all], input), 'AI_REVIEW_PROTOCOL_ERROR');
});

const rule: any = { pairs: [{ preferred: 'boken', others: ['boka'] }], indefinite: { noun: 'bok', articles: ['en', 'ei'] } };
for (const [ex, h, want] of [
  ['Jeg leser en bok.', ['bok'], ['bok (ei bok)']],
  ['Jeg leser en bok.', ['leser', 'en bok'], ['leser', 'en bok (ei bok)']],
  ['Jeg leste boken.', ['leste', 'boken'], ['leste', 'boken (boka)']],
  ['Jeg leste boka.', ['boka'], ['boken (boka)']],
] as const) {
  test(`gender highlights: ${ex} ${h.join('+')}`, () => {
    const after = applyGenderAlternatives(ex, rule);
    const got = genderHighlights(ex, after, [...h]) as string[];
    assert.deepEqual(got, want);
    assert.ok(fragmentRanges(after, got));
  });
}
test('gender highlights: unchanged example -> same array', () => {
  const h = ['sover'];
  assert.equal(genderHighlights('Han sover.', 'Han sover.', h), h);
});

test('empty answer is named in the diagnostic line', () => {
  const d = { proposed_sense_refs: [], allowed_refs: [], default_main_sense: null,
    translations: { uk: [], en: [] }, translation_counts: { uk: 0, en: 0 }, two_translations_allowed: false };
  assert.match(senseDiagnosticLine('AI_SINGLE_TRANSLATION_REQUIRED', d), /^AI_SINGLE_TRANSLATION_REQUIRED \(no translation returned/);
  const two = { ...d, translations: { uk: ['a', 'b'], en: [] }, translation_counts: { uk: 2, en: 0 } };
  assert.match(senseDiagnosticLine('AI_SINGLE_TRANSLATION_REQUIRED', two), /^AI_SINGLE_TRANSLATION_REQUIRED: named/);
});
