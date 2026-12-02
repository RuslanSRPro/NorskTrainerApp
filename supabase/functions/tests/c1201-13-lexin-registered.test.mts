// C-1201-13 (decided 02.12.2026): Lexin's own entry of a whole multiword unit and its registered idiom (with its own
// gloss) are registered entries of the expression (rank 5: registered_entry + quality registered_entry), so an
// expression confirmed only by Lexin gets its catalog row (C-1201-11/12) and enrichment. The same text found only
// elsewhere in the answer stays a usage signal (rank 3). A single word is unchanged.
// node --experimental-transform-types --test supabase/functions/tests/c1201-13-lexin-registered.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

let ukr = '[]';
let nob = '[]';
globalThis.fetch = (async (input: any) => new Response(String(input?.url ?? input).includes('ukrainsk') ? ukr : nob,
  { status: 200 })) as typeof fetch;
const { checkLexinLive } = await import('../verification/adapters/lexin.ts');
const fixture = (name: string) => readFileSync(new URL(`./fixtures/lexin_eng/${name}`, import.meta.url), 'utf8');
const answer = (nodes: any[]) => JSON.stringify({ result: [nodes] });
const rank5 = (r: any) => r.registered_entry === true && r.quality === 'registered_entry';

test('ta vare på: the registered idiom inside the entry "vare" is a registered entry of the expression', async () => {
  ukr = fixture('ta_vare_paa_eng0.json');
  const r: any = await checkLexinLive('ta vare på', 'ta vare på', 'expression');
  assert.ok(rank5(r));
  assert.equal(r.whole_unit_match, true);
  assert.equal(r.usage_match, false);
  assert.match(r.evidence_label, /registered idiom inside entry 5356/);
});

test('own Lexin entry of the whole multiword unit -> registered entry', async () => {
  ukr = answer([{ id: '900', type: 'E-lem', text: 'i dag' }, { id: '900', type: 'E-kat', text: 'adverb' },
    { id: '900', type: 'E-def', text: 'denne dagen' }]);
  const r: any = await checkLexinLive('i dag', 'i dag', null);
  assert.ok(rank5(r));
  assert.equal(r.usage_match, false);
});

test('the text only in an example of another entry stays a usage signal (rank 3)', async () => {
  ukr = answer([{ id: '901', type: 'E-lem', text: 'middag' }, { id: '901', type: 'E-eks', text: 'spise middag' }]);
  const r: any = await checkLexinLive('spise middag', 'spise middag', null);
  assert.equal(r.registered_entry, false);
  assert.equal(r.quality, 'learner_dictionary');
  assert.equal(r.usage_match, true);
});

test('a registered idiom outranks the same text found elsewhere in the answer', async () => {
  ukr = answer([{ id: '902', type: 'E-lem', text: 'vare' }, { id: '902', type: 'E-idi', text: 'ta vare på (passe)' },
    { id: '903', type: 'E-lem', text: 'barn' }, { id: '903', type: 'E-eks', text: 'ta vare på' }]);
  const r: any = await checkLexinLive('ta vare på', 'ta vare på', null);
  assert.ok(rank5(r));
});

test('an idiom without its own gloss is not a registered entry', async () => {
  ukr = answer([{ id: '904', type: 'E-lem', text: 'vare' }, { id: '904', type: 'E-idi', text: 'ta vare på' }]);
  const r: any = await checkLexinLive('ta vare på', 'ta vare på', null);
  assert.equal(r.registered_entry, false);
});

test('single word: unchanged (registered lemma, quality learner_dictionary)', async () => {
  ukr = fixture('ta_eng0.json');
  const r: any = await checkLexinLive('ta', 'ta', 'verb');
  assert.equal(r.registered_entry, true);
  assert.equal(r.quality, 'learner_dictionary');
});

test('C-1201-16: the one-letter word "i" - its own entry is a registered entry, like any single word', async () => {
  ukr = answer([{ id: '905', type: 'E-lem', text: 'i' }, { id: '905', type: 'E-kat', text: 'preposisjon' }]);
  const r: any = await checkLexinLive('i', 'i', null);
  assert.equal(r.quality, 'learner_dictionary');
  assert.equal(r.registered_entry, true);
  assert.equal(r.usage_match, false);
});

test('C-1201-16: an idiom only in the bokmål-bokmål answer (Ukrainian answer empty) confirms the unit', async () => {
  ukr = '[]';
  nob = answer([{ id: '906', type: 'N-lem', text: 'vare' }, { id: '906', type: 'N-idi', text: 'ta vare på (passe)' }]);
  const r: any = await checkLexinLive('ta vare på', 'ta vare på', null);
  nob = '[]';
  assert.ok(rank5(r));
  assert.match(r.evidence_label, /registered idiom inside entry 906 \(nob-nob\)/);
  // C-1201-17b: its gloss reaches the sense records (the AI's dictionary explanation)
  assert.ok((r.senses ?? []).some((x: any) => x.kind === 'idiom' && x.lemma === 'ta vare på' && x.definition === 'passe'));
});

test('C-1201-16: a multiword text hit in the Ukrainian answer gives way to the idiom of the bokmål-bokmål answer', async () => {
  ukr = answer([{ id: '907', type: 'E-lem', text: 'barn' }, { id: '907', type: 'E-eks', text: 'ta vare på' }]);
  nob = answer([{ id: '908', type: 'N-lem', text: 'vare' }, { id: '908', type: 'N-idi', text: 'ta vare på (passe)' }]);
  const r: any = await checkLexinLive('ta vare på', 'ta vare på', null);
  nob = '[]';
  assert.ok(rank5(r));
});
