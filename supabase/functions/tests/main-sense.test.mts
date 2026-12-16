// C-1117-05: main sense of a card (package B1). node --experimental-strip-types --test supabase/functions/tests/main-sense.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { sourceSenseError, defaultMainSense, basisSenses, noArticleContext } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { MAIN_SENSE_BY_SENTENCE_ENABLED } from '../ai-enrichment-worker/main-sense-rules.ts';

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
// C-1117-19: the sentence no longer chooses the card's main sense (MAIN_SENSE_BY_SENTENCE_ENABLED = false)
test('the sentence of this occurrence does not change the card main sense, even with a real fragment', () => {
  assert.equal(MAIN_SENSE_BY_SENTENCE_ENABLED, false);
  const c = lyse(sentence('Han tente en lyse i mørket.'));
  assert.equal(ask(c, { sense_refs: ['36320:4'], main_sense_evidence: 'tente en lyse' }), 'AI_MAIN_SENSE_UNDETERMINED');
  assert.equal(ask(c, { sense_refs: ['36320:4'], main_sense_evidence: 'brukte tran' }), 'AI_MAIN_SENSE_UNDETERMINED');
  assert.equal(ask(c, { sense_refs: ['36320:2'], main_sense_evidence: 'tente en lyse' }), null);   // the card's own first sense
});
// R2 (27.11.2026): on an ORDERED basis the first ordinary sense decides; an old choice is no longer a fallback
test('ordered basis: a previous choice does not override the first sense; a sentence neither (R2, C-1117-19)', () => {
  const c = lyse({ previous_main_sense: '36320:4' });
  assert.equal(ask(c, { sense_refs: ['36320:4'] }), 'AI_MAIN_SENSE_UNDETERMINED');
  assert.equal(ask(c, { sense_refs: ['36320:2'] }), null);
  assert.equal(ask(lyse({ previous_main_sense: '36320:4', ...sentence('Lampen brant med lyse.') }),
    { sense_refs: ['36320:4'], main_sense_evidence: 'Lampen brant med lyse' }), 'AI_MAIN_SENSE_UNDETERMINED');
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
// C-1117-19: Lexin records come in Lexin's own order (resArray, C-1117-18): the first record with its own Ukrainian
// translation is the default main sense (the same entry the card pins), none such -> the first record
test('Lexin records in Lexin order: the first one with a Lexin uk translation is the default', () => {
  const c = noArticleContext('lyse', 'verb', { Lexin: 'Lexin (verb): sense lexin:2757 (pol-1): gi ifra seg lys | sense lexin:2758 (pol-2): rette lys' }, { basisSource: 'Lexin' });
  assert.equal(defaultMainSense(JSON.parse(c)), 'lexin:2757');
  assert.equal(ask(c, { sense_refs: ['lexin:2757'] }), null);
  assert.equal(ask(c, { sense_refs: ['lexin:2758'] }), 'AI_MAIN_SENSE_UNDETERMINED');
  assert.equal(ask(JSON.stringify({ ...JSON.parse(c), previous_main_sense: 'lexin:2758' }), { sense_refs: ['lexin:2758'] }), 'AI_MAIN_SENSE_UNDETERMINED');   // R2
  const uk = noArticleContext('lyse', 'verb', { Lexin: 'Lexin (verb): sense lexin:2757 (pol-1): gi ifra seg lys | sense lexin:2758 (pol-2): rette lys; Lexin uk translation: світити' }, { basisSource: 'Lexin' });
  assert.equal(defaultMainSense(JSON.parse(uk)), 'lexin:2758');
});
test('one sense: nothing to choose, nothing required', () => {
  const c = noArticleContext('lyse', 'adverb', { NAOB: 'NAOB lyse_5 (adverb): sense 52978891 [muntlig]: lyst; helt' }, { basisSource: 'NAOB' });
  assert.equal(ask(c, { sense_refs: [] }), null);
});
test('a kept old translation (G7) is not asked for a new proof', () => {
  assert.equal(ask(lyse(), { kept_translation: true, sense_refs: [] }), null);
});
// C-1117-25: the previous main sense is used only when it is valid for today's basis and was a real choice
import { previousMainSenseSkip, senseRefusalDiagnostic } from '../ai-enrichment-worker/pos-sense-guard.ts';
test('previous main sense: kept only when accepted, a distinct choice and in today\'s basis', () => {
  const c = JSON.parse(lyse());
  const ev = (status: string, refs: string[]) => ({ review: { status, approved_proposal: { answer: { sense_refs: refs } } } });
  assert.equal(previousMainSenseSkip(c, '36320:4', ev('accepted', ['36320:4'])), null);
  assert.equal(previousMainSenseSkip(c, '36320:4', ev('rejected', ['36320:4'])), 'previous_not_accepted');
  // bok II: two translations with one sense - not a main-sense choice by today's rules
  assert.equal(previousMainSenseSkip(c, '36320:4', ev('accepted', ['36320:4', '36320:4'])), 'previous_answer_duplicate_senses');
  assert.equal(previousMainSenseSkip(c, '99999:1', ev('accepted', ['99999:1'])), 'previous_not_in_basis');
});
test('a main-sense refusal keeps what the AI named, the previous choice and the allowed senses', () => {
  const ctx = lyse({ previous_main_sense: '36320:2' });
  const input = { ref: 0, lemma: 'lyse', pos: 'noun', context: ctx, missing: ['translation_ua', 'translation_en'],
    answer: { translation_ua: ['смолоскип'], translation_en: ['torch'], sense_refs: ['36320:4'] } };
  assert.equal(sourceSenseError(input), 'AI_MAIN_SENSE_UNDETERMINED');
  const d = senseRefusalDiagnostic(input);
  assert.deepEqual(d.proposed_sense_refs, ['36320:4']);
  assert.equal(d.previous_main_sense, '36320:2');
  assert.deepEqual(d.allowed_refs, ['36320:2', '36320:4']);
  assert.equal(d.default_main_sense, '36320:2');
});

// C-1117-31: (a) several meanings in one line are several translations; (b) a failed second translation is dropped;
// (c) a missing main-sense reference is named by the code (previous choice, else default) before the review
import { normalizeSenseAnswer } from '../ai-enrichment-worker/pos-sense-guard.ts';
test('(a) one line with several meanings separated by ";" is not one translation (also a kept old one)', () => {
  const kept = { kept_translation: true, translation_ua: ['встановити; збудувати; підняти (ціни)'], translation_en: ['set up'], sense_refs: [] };
  assert.equal(ask(lyse(), kept), 'AI_SINGLE_TRANSLATION_REQUIRED');
  // C-1216-22 (D115, decided 16.12.2026): a comma list is several translations too; was null (only ";" was counted)
  assert.equal(ask(lyse(), { kept_translation: true, translation_ua: ['тримати під наглядом, пильнувати'], translation_en: ['watch'], sense_refs: [] }), 'AI_SINGLE_TRANSLATION_REQUIRED');
  assert.equal(ask(lyse(), { kept_translation: true, translation_ua: ['місце, звідки видно'], translation_en: ['watch'], sense_refs: [] }), null);
});
test('(b) two translations that may not stay: the first one with the main sense is kept', () => {
  const m = ['translation_ua', 'translation_en'];
  // two Ukrainian, one English (bøk / hisse: AI_SENSE_AMBIGUOUS before)
  const a = normalizeSenseAnswer(lyse(), m, { translation_ua: ['ворвань', 'смолоскип'], translation_en: ['train oil'], sense_refs: ['36320:2', '36320:4'] });
  assert.deepEqual([a.translation_ua, a.translation_en, a.sense_refs], [['ворвань'], ['train oil'], ['36320:2']]);
  assert.deepEqual(a.normalized_by, ['second_translation_dropped']);
  assert.equal(ask(lyse(), a), null);
  // two allowed (two ordinary senses, one ref each, same counts): unchanged
  const two = { translation_ua: ['ворвань', 'смолоскип'], translation_en: ['train oil', 'torch'], sense_refs: ['36320:2', '36320:4'] };
  assert.equal(normalizeSenseAnswer(lyse(), m, two), two);
});
test('(c) no sense named: the expected main sense (ordered: the first sense, R2) is named for the review', () => {
  const m = ['translation_ua', 'translation_en'];
  const plain = normalizeSenseAnswer(lyse(), m, { translation_ua: ['ворвань'], translation_en: ['train oil'], sense_refs: [] });
  assert.deepEqual(plain.sense_refs, ['36320:2']);
  assert.deepEqual(plain.normalized_by, ['main_sense_named_by_code']);
  const prev = normalizeSenseAnswer(lyse({ previous_main_sense: '36320:4' }), m, { translation_ua: ['смолоскип'], translation_en: ['torch'] });
  assert.deepEqual(prev.sense_refs, ['36320:2']);   // R2: ordered basis, the old choice is not used
  // only an example asked: nothing to name
  const ex = { example_nb: 'x' };
  assert.equal(normalizeSenseAnswer(lyse(), ['example'], ex), ex);
});

test('single own sense: bind missing/article ref, reject another article', async () => {
  const { normalizeSenseAnswer } = await import('../ai-enrichment-worker/pos-sense-guard.ts');
  const source = JSON.parse(lyse());
  source.senses = source.senses.slice(0, 1);
  const c = JSON.stringify(source);
  for (const refs of [[], ['36320']]) {
    const a = normalizeSenseAnswer(c, ['translation_ua'], { translation_ua: ['x'], sense_refs: refs });
    assert.deepEqual(a.sense_refs, ['36320:2']);
    assert.equal(ask(c, a), null);
  }
  const foreign = normalizeSenseAnswer(c, ['translation_ua'], { translation_ua: ['x'], sense_refs: ['999:2'] });
  assert.equal(ask(c, foreign), 'AI_SENSE_REF_UNKNOWN');
});
