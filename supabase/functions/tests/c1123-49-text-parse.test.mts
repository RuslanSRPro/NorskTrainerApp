// C-1123-49: sentence ends survive tokenizing; one-letter words; "adverb" is not a verb in candidates
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { planItems, sentenceEndTokens } from '../analyze-text/grammar-parser.ts';
import { generateExpressionCandidates } from '../analyze-text/candidate-generator.ts';
import { tokenize } from '../_shared/nlp/normalize.ts';

const verbMaps = { presensToInfinitiv: new Map(), perfektumToInfinitiv: new Map() };
const dict = new Map([['ta med', { id: 'e1', lemma: 'ta med', display_form: 'ta med', normalized_key: 'ta med', pos: 'expression', expression_subtype: null, token_len: 2 }]]);
const POS: Record<string, string> = { ta: 'verb', med: 'preposition', i: 'preposition', nå: 'adverb', til: 'preposition', er: 'verb' };
const resolve = async (s: string) => {
  const w = s.toLowerCase(); const pos = POS[w] ?? 'noun';
  return [{ lexeme_id: `id-${w}`, lemma: w === 'er' ? 'være' : w, pos, form_type: 'lemma', grammatical_features: {}, confidence: 'high', source: 't' }] as any;
};

test('sentence ends: indexes match tokenize()', () => {
  const text = 'Det kan du ta. Med tiden blir det bedre! Ja?';
  assert.deepEqual([...sentenceEndTokens(text)], [3, 8, 9]);
  assert.equal(tokenize(text).length, 10);
  assert.deepEqual([...sentenceEndTokens('Ingen slutt her')], []);
});

test('no expression across a full stop; the same expression inside one sentence is found', async () => {
  const across = await planItems('Det kan du ta. Med tiden blir det bedre.', dict as any, verbMaps, resolve);
  assert.ok(!across.some((i) => i.match_type === 'expression'));
  const inside = await planItems('Du kan ta med boka.', dict as any, verbMaps, resolve);
  assert.ok(inside.some((i) => i.match_type === 'expression' && i.normalized_lemma === 'ta med'));
});

test('"i" is a word: Jeg er i Oslo keeps i', async () => {
  const items = await planItems('Jeg er i Oslo.', new Map() as any, verbMaps, resolve);
  assert.ok(items.some((i) => (i.surface_form ?? i.raw_input) === 'i'));
  const marker = await planItems('å ta', new Map() as any, verbMaps, resolve);
  assert.ok(!marker.some((i) => (i.surface_form ?? i.raw_input) === 'å'));
});

test('candidates: adverb is not a verb; no candidate across a sentence end', async () => {
  const items = await planItems('Han kommer nå til byen.', new Map() as any, verbMaps, resolve);
  assert.ok(!generateExpressionCandidates(items).some((c) => c.normalized_lemma === 'nå til'));
  const text = 'Jeg må ta. Med deg går det bra.';
  const two = await planItems(text, new Map() as any, verbMaps, resolve);
  assert.ok(generateExpressionCandidates(two).some((c) => c.normalized_lemma === 'ta med'), 'without ends (old behaviour)');
  assert.ok(!generateExpressionCandidates(two, sentenceEndTokens(text)).some((c) => c.normalized_lemma === 'ta med'));
});

import { selectByContext } from '../analyze-text/surface-resolver-v2.ts';

const row = (lemma: string, pos: string) => ({ lexeme_id: `${lemma}-${pos}`, lemma, pos, form_types: [], sources: ['lexemes'],
  evidence: null, base_confidence: null, base_priority: null });

test('a single word keeps every part of speech (resolver): preposition next to a verb, no context', () => {
  const none = { prev: null, next: null };
  const r = selectByContext([row('for', 'preposition'), row('fare', 'verb'), row('for', 'noun')], {}, none);
  assert.deepEqual(r.map((x) => x.pos).sort(), ['noun', 'preposition', 'verb']);
  assert.deepEqual(selectByContext([row('i', 'preposition')], {}, none).map((x) => [x.pos, x.confidence]), [['preposition', 'high']]);
  // with a neighbour the context rules are unchanged (subject pronoun + verb)
  const ctx = selectByContext([row('for', 'preposition'), row('fare', 'verb')], { prevToken: 'jeg' }, none);
  assert.deepEqual(ctx.map((x) => x.pos), ['verb']);
});

test('a single word keeps every part of speech (parser): nå and sitt alone', async () => {
  const two = (a: [string, string], b: [string, string]) => async () => [a, b].map(([lemma, pos]) =>
    ({ lexeme_id: `${lemma}-${pos}`, lemma, pos, form_type: 'lemma', grammatical_features: {}, confidence: 'medium', source: 't' })) as any;
  const na = await planItems('nå', new Map() as any, verbMaps, two(['nå', 'verb'], ['nå', 'adverb']), { isolatedMode: true });
  assert.deepEqual(na.map((i) => i.pos).sort(), ['adverb', 'verb']);
  const sitt = await planItems('sitt', new Map() as any, verbMaps, two(['sin', 'pronoun'], ['sitte', 'verb']), { isolatedMode: true });
  assert.deepEqual(sitt.map((i) => i.pos).sort(), ['pronoun', 'verb']);
  const inText = await planItems('Det virker bra nå.', new Map() as any, verbMaps, two(['nå', 'verb'], ['nå', 'adverb']));
  assert.ok(inText.filter((i) => i.surface_form === 'nå').every((i) => i.pos === 'adverb'));
});
