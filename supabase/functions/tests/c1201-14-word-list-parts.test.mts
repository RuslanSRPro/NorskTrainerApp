// C-1201-14 (decided 02.12.2026): a word-list entry that becomes a whole-entry candidate is planned ALONE - no found
// shorter expression, leftover word or generated candidate beside it ("holde seg inn" gave three items and "inn"
// brought its own family). Covered entries and single words keep their items.
// node --experimental-transform-types --test supabase/functions/tests/c1201-14-word-list-parts.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { planItems } from '../analyze-text/grammar-parser.ts';
import { generateExpressionCandidates, wordListEntryItems } from '../analyze-text/candidate-generator.ts';

const verbMaps = { presensToInfinitiv: new Map(), perfektumToInfinitiv: new Map() };
const expr = (k: string, id: string) => [k, { id, lemma: k, display_form: k, normalized_key: k, pos: 'expression',
  expression_subtype: null, token_len: k.split(' ').length }];
const dict = new Map([expr('holde seg', 'e1'), expr('komme opp', 'e2')] as any);
const POS: Record<string, string> = { holde: 'verb', seg: 'pronoun', inn: 'adverb', inne: 'adverb', komme: 'verb',
  opp: 'adverb', spise: 'verb', middag: 'noun', frisk: 'adjective' };
const resolve = async (s: string) => {
  const w = s.toLowerCase();
  return [{ lexeme_id: `id-${w}`, lemma: w, pos: POS[w] ?? 'noun', form_type: 'lemma', grammatical_features: {},
    confidence: 'high', source: 't' }] as any;
};
const plan = async (entry: string) => {
  const items = await planItems(entry, dict as any, verbMaps, resolve);
  items.push(...generateExpressionCandidates(items));
  return { before: items.map((i) => i.normalized_lemma), after: wordListEntryItems(entry, items) };
};

test('"holde seg inn": only the whole entry - no "holde seg", no "inn"', async () => {
  const { before, after } = await plan('holde seg inn');
  assert.ok(before.includes('holde seg') && before.includes('inn'));        // what the planner found
  assert.deepEqual(after.map((i) => i.normalized_lemma), ['holde seg inn']);
  assert.equal((after[0] as any).candidate_strategy, 'word_list_entry');
});

test('"spise middag": one unconfirmed candidate, its words are not planned', async () => {
  const { after } = await plan('spise middag');
  assert.deepEqual(after.map((i) => i.normalized_lemma), ['spise middag']);
});

test('an entry the catalog covers, and a single word, keep their items', async () => {
  const covered = await plan('komme opp');
  assert.deepEqual(covered.after.map((i) => i.normalized_lemma), covered.before);
  const single = await plan('frisk');
  assert.deepEqual(single.after.map((i) => i.normalized_lemma), ['frisk']);
});
