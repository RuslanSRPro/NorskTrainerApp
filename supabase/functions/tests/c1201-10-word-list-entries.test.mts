// C-1201-10 (decided 02.12.2026): word-list entries split by line, comma and semicolon; an entry of 2+ words that no
// found expression covers becomes ONE whole-entry candidate (ordinary candidate path; free combinations stay unconfirmed)
// node --experimental-transform-types --test supabase/functions/tests/c1201-10-word-list-entries.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { planItems } from '../analyze-text/grammar-parser.ts';
import { generateExpressionCandidates, wholeEntryCandidate } from '../analyze-text/candidate-generator.ts';

const verbMaps = { presensToInfinitiv: new Map(), perfektumToInfinitiv: new Map() };
const expr = (k: string, id: string) => [k, { id, lemma: k, display_form: k, normalized_key: k, pos: 'expression',
  expression_subtype: null, token_len: k.split(' ').length }];
const dict = new Map([expr('holde seg', 'e1'), expr('ta det med ro', 'e2')] as any);
const POS: Record<string, string> = { holde: 'verb', spise: 'verb', seg: 'pronoun', inne: 'adverb', middag: 'noun',
  ta: 'verb', det: 'pronoun', med: 'preposition', ro: 'noun', frisk: 'adjective' };
const resolve = async (s: string) => {
  const w = s.toLowerCase();
  return [{ lexeme_id: `id-${w}`, lemma: w, pos: POS[w] ?? 'noun', form_type: 'lemma', grammatical_features: {},
    confidence: 'high', source: 't' }] as any;
};
const plan = async (entry: string) => {
  const items = await planItems(entry, dict as any, verbMaps, resolve);
  items.push(...generateExpressionCandidates(items));
  const whole = wholeEntryCandidate(entry, items);
  return { items, whole };
};

test('"holde seg inne": the catalog covers only "holde seg" -> one whole-entry candidate', async () => {
  const { items, whole } = await plan('holde seg inne');
  assert.ok(items.some((i) => i.match_type === 'expression' && i.normalized_lemma === 'holde seg'));
  assert.ok(whole);
  assert.equal(whole!.normalized_lemma, 'holde seg inne');
  assert.equal(whole!.match_type, 'expression');
  assert.equal(whole!.expression_id, null);
  assert.equal(String(whole!.match_strategy), 'candidate_generator');   // takes the catalog bridge / verification path
  assert.equal((whole as any).candidate_strategy, 'word_list_entry');
  assert.deepEqual([whole!.token_start, whole!.token_end], [0, 2]);
});

test('"spise middag" (free combination) is only a candidate - never an expression without a dictionary', async () => {
  const { whole } = await plan('spise middag');
  assert.ok(whole);
  assert.equal(whole!.expression_id, null);
  assert.equal(whole!.resolved, null);
});

test('an entry the catalog covers completely, and a single word, give no extra candidate', async () => {
  assert.equal((await plan('ta det med ro')).whole, null);
  assert.equal((await plan('frisk')).whole, null);
});

test('analyze-text: every word-list entry is planned alone, split by line, comma and semicolon', () => {
  const src = readFileSync(new URL('../analyze-text/index.ts', import.meta.url), 'utf8').replace(/\r\n/g, '\n');
  assert.match(src, /if \(isolatedMode\) \{/);
  assert.match(src, /for \(const line of text\.split\(\/\\r\?\\n\|\[,;\]\/\)\) \{/);
  // C-1201-14: the planner keeps only the entry when it becomes a whole-entry candidate (c1201-14 test)
  assert.match(src, /const entryItems = wordListEntryItems\(line, lineItems\);\s+for \(const item of entryItems\) \{/);
  assert.deepEqual('frisk, ta det med ro; holde seg inne\nspise middag'.split(/\r?\n|[,;]/).map((x) => x.trim()),
    ['frisk', 'ta det med ro', 'holde seg inne', 'spise middag']);
});
