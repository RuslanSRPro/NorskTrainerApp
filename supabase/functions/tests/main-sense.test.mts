// C-1117-05: main sense of a card (package B1). node --experimental-strip-types --test supabase/functions/tests/main-sense.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { sourceSenseError, defaultMainSense, basisSenses, noArticleContext } from '../ai-enrichment-worker/pos-sense-guard.ts';

// lyse, noun, Ordbøkene article 36320: two senses of ONE article (checked on the saved article)
const lyse = (extra: Record<string, unknown> = {}) => JSON.stringify({ dictionary: 'bm', article_id: '36320', lemma: 'lyse', pos: 'noun',
  definitions: ['tran brukt som lampeolje', 'liten fakkel'], examples: [], translation_constraints: [],
  senses: [{ sense_id: '36320:2', sense_no: '1', definition: 'tran brukt som lampeolje', examples: [] },
           { sense_id: '36320:4', sense_no: '2', definition: 'liten fakkel', examples: [] }], ...extra });
const ask = (context: string, answer: any) => sourceSenseError({ ref: 0, lemma: 'lyse', pos: JSON.parse(context).pos, context,
  missing: ['translation_ua', 'translation_en'], answer: { translation_ua: ['x'], translation_en: ['y'], ...answer } });
const sentence = (s: string) => ({ usage: { status: 'sentence', sentence: s, target: 'lyse', token_index: 3, token_count: 1, occurrence: 't5' } });

test('editorial article: the first sense is the default main sense', () => {
  assert.equal(defaultMainSense(JSON.parse(lyse())), '36320:2');
  assert.equal(ask(lyse(), { sense_refs: ['36320:2'] }), null);
  assert.equal(ask(lyse(), { sense_refs: ['36320:4'] }), 'AI_MAIN_SENSE_UNDETERMINED');   // no reason for the 2nd
  assert.equal(ask(lyse(), { sense_refs: [] }), 'AI_MAIN_SENSE_UNDETERMINED');
});
test('the sentence of this occurrence can choose another sense, with a real fragment', () => {
  const c = lyse(sentence('Han tente en lyse i mørket.'));
  assert.equal(ask(c, { sense_refs: ['36320:4'], main_sense_evidence: 'tente en lyse' }), null);
  assert.equal(ask(c, { sense_refs: ['36320:4'], main_sense_evidence: 'brukte tran' }), 'AI_MAIN_SENSE_UNDETERMINED'); // not in sentence
});
test('a previous choice is kept unless the sentence gives a reason', () => {
  const c = lyse({ previous_main_sense: '36320:4' });
  assert.equal(ask(c, { sense_refs: ['36320:4'] }), null);
  assert.equal(ask(c, { sense_refs: ['36320:2'] }), 'AI_MAIN_SENSE_UNDETERMINED');
  assert.equal(ask(lyse({ previous_main_sense: '36320:4', ...sentence('Lampen brant med lyse.') }),
    { sense_refs: ['36320:2'], main_sense_evidence: 'Lampen brant med lyse' }), null);
});
test('a hint source is never a translation reference', () => {
  assert.equal(ask(lyse(), { sense_refs: ['lexin:2757'] }), 'AI_SENSE_REF_UNKNOWN');
});
test('NAOB basis: senses with a restrictive label are skipped for the default', () => {
  const c = noArticleContext('lyse', 'noun', { NAOB: 'NAOB lyse_4 (substantiv): sense 52978823 (1) [mest dialektalt]: (dags)lys | sense 52978826 (2) [vanlig]: oppklaring',
    Wiktionary: 'Wiktionary (substantiv): sense wiktionary:noun:1: lys' }, { basisSource: 'NAOB' });
  assert.deepEqual(basisSenses(JSON.parse(c)).senses.map((s) => s.ref), ['52978823', '52978826']);
  assert.equal(defaultMainSense(JSON.parse(c)), '52978826');
  assert.equal(ask(c, { sense_refs: ['wiktionary:noun:1'] }), 'AI_SENSE_REF_UNKNOWN');
});
test('Lexin entries (pol-) are unordered: no default, the sentence or a previous choice is needed', () => {
  const c = noArticleContext('lyse', 'verb', { Lexin: 'Lexin (verb): sense lexin:2758 (pol-2): rette lys | sense lexin:2757 (pol-1): gi ifra seg lys' }, { basisSource: 'Lexin' });
  assert.equal(defaultMainSense(JSON.parse(c)), null);
  assert.equal(ask(c, { sense_refs: ['lexin:2757'] }), 'AI_MAIN_SENSE_UNDETERMINED');
  assert.equal(ask(JSON.stringify({ ...JSON.parse(c), previous_main_sense: 'lexin:2757' }), { sense_refs: ['lexin:2757'] }), null);
});
test('one sense: nothing to choose, nothing required', () => {
  const c = noArticleContext('lyse', 'adverb', { NAOB: 'NAOB lyse_5 (adverb): sense 52978891 [muntlig]: lyst; helt' }, { basisSource: 'NAOB' });
  assert.equal(ask(c, { sense_refs: [] }), null);
});
test('a kept old translation (G7) is not asked for a new proof', () => {
  assert.equal(ask(lyse(), { kept_translation: true, sense_refs: [] }), null);
});
