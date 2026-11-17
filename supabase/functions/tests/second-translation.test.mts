// C-1117-06: second translation of a word (another ordinary sense of its own basis).
// node --experimental-strip-types --test supabase/functions/tests/second-translation.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { sourceSenseError, twoTranslationsAllowed, secondTranslationPossible, noArticleContext, buildEnrichmentEvidence } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { createTranslationBinding, boundAiReviewReason, AI_QUALITY_VERSION } from '../_shared/ai-review-binding.ts';

// lyse, noun, Ordbøkene article 36320: two senses of ONE article (tran / liten fakkel)
const lyse = JSON.stringify({ dictionary: 'bm', article_id: '36320', lemma: 'lyse', pos: 'noun',
  definitions: ['tran brukt som lampeolje', 'liten fakkel'], examples: [], translation_constraints: [],
  senses: [{ sense_id: '36320:2', sense_no: '1', definition: 'tran brukt som lampeolje', examples: [] },
           { sense_id: '36320:4', sense_no: '2', definition: 'liten fakkel', examples: [] }] });
const two = { translation_ua: ['ворвань', 'смолоскип'], translation_en: ['train oil', 'torch'] };
const ask = (context: string, answer: any) => sourceSenseError({ ref: 0, lemma: 'lyse', pos: 'noun', context,
  missing: ['translation_ua', 'translation_en'], answer });

test('one article, two different senses: a second translation is allowed, main sense first', () => {
  assert.equal(secondTranslationPossible(JSON.parse(lyse)), true);
  assert.equal(twoTranslationsAllowed(JSON.parse(lyse), { sense_refs: ['36320:2', '36320:4'] }), true);
  assert.equal(ask(lyse, { ...two, sense_refs: ['36320:2', '36320:4'] }), null);
});
test('never two translations of one sense, never without two named senses', () => {
  assert.equal(ask(lyse, { ...two, sense_refs: ['36320:2', '36320:2'] }), 'AI_SINGLE_TRANSLATION_REQUIRED');
  assert.equal(ask(lyse, { ...two, sense_refs: ['36320:2'] }), 'AI_SINGLE_TRANSLATION_REQUIRED');
  assert.equal(ask(lyse, { ...two, sense_refs: [] }), 'AI_SINGLE_TRANSLATION_REQUIRED');
});
test('the second sense must be of the basis, not of a hint source', () => {
  assert.equal(twoTranslationsAllowed(JSON.parse(lyse), { sense_refs: ['36320:2', 'lexin:2757'] }), false);
});
test('one translation stays the normal case', () => {
  assert.equal(ask(lyse, { translation_ua: ['ворвань'], translation_en: ['train oil'], sense_refs: ['36320:2'] }), null);
});
test('a word with one sense never gets a second translation', () => {
  const one = JSON.stringify({ ...JSON.parse(lyse), definitions: ['liten fakkel'], senses: undefined });
  assert.equal(secondTranslationPossible(JSON.parse(one)), false);
});
test('NAOB basis: a second sense with a restrictive label is not allowed', () => {
  const c = noArticleContext('lyse', 'noun', { NAOB: 'NAOB lyse_4 (substantiv): sense 52978823 (1) [mest dialektalt]: (dags)lys | sense 52978826 (2) [vanlig]: oppklaring' }, { basisSource: 'NAOB' });
  assert.equal(twoTranslationsAllowed(JSON.parse(c), { sense_refs: ['52978826', '52978823'] }), false);
});
test('several NAOB articles are not one basis: no second translation', () => {
  const c = noArticleContext('lyse', 'noun', { NAOB: 'NAOB lyse_3 (substantiv): sense 111 (1): a | NAOB lyse_4 (substantiv): sense 222 (1): b' }, { basisSource: 'NAOB' });
  assert.equal(secondTranslationPossible(JSON.parse(c)), false);
});
test('binding: each row binds to its value; only the first value counts as the card translation', () => {
  const id = 'eadd338c-e163-49fa-8c8a-923f29c9e867';
  const review = { version: AI_QUALITY_VERSION, status: 'accepted', provider: 'gemini', model: 'test', reason: 'test only',
    reviewed_at: '2026-11-17T00:00:00Z', approved_proposal: { context: JSON.parse(lyse), missing: ['translation_ua'],
    answer: { translation_ua: ['ворвань', 'смолоскип'], sense_refs: ['36320:2', '36320:4'] } } };
  const row = (value: string, rank: number) => ({ locale: 'uk', value, original_value: value, lexeme_id: id, expression_id: null,
    provider: 'ai_fallback', canonical: true, source_pos: 'noun', translation_rank: rank, translation_type: 'primary',
    current_article_ids: ['36320'], enrichment_evidence: buildEnrichmentEvidence(lyse, review, { lexemeId: id, languageCode: 'uk', value }) });
  const entity = { entity_id: id, lemma: 'lyse', pos: 'noun' };
  assert.equal(boundAiReviewReason(entity, row('ворвань', 1)), null);
  assert.equal(createTranslationBinding(lyse, review, { lexemeId: id, languageCode: 'uk', value: 'смолоскип' }).value, 'смолоскип');
  assert.equal(boundAiReviewReason(entity, row('смолоскип', 1)), 'AI_REVIEW_PROPOSAL_MISMATCH');
  assert.equal(boundAiReviewReason(entity, row('смолоскип', 2)), 'AI_REVIEW_PRIMARY_CANONICAL_REQUIRED');
  assert.throws(() => createTranslationBinding(lyse, review, { lexemeId: id, languageCode: 'uk', value: 'інше' }), /AI_REVIEWED_CONTENT_MISMATCH/);
  const three = { ...review, approved_proposal: { ...review.approved_proposal, answer: { translation_ua: ['a', 'b', 'c'] } } };
  assert.throws(() => createTranslationBinding(lyse, three, { lexemeId: id, languageCode: 'uk', value: 'a' }), /AI_REVIEWED_CONTENT_MISMATCH/);
});
