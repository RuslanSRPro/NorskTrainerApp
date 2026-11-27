// R6 / R7 (27.11.2026): the meaning hint of a "≈" expression; the source of a word without explanation by content.
// node --experimental-strip-types --test supabase/functions/tests/r6-r7-basis-choice.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext } from '../ai-enrichment-worker/expression-quality.ts';
import { chooseFallbackSource } from '../ai-enrichment-worker/source-cascade.ts';

const L = 'gi beskjed';
const root = [{ lemma: 'meddele', pos: 'verb', gloss: 'gi melding om' }];
const row = (ve: any, extra: any = {}) => ({ id: 'ex-1', lemma: L, pos: 'expression', raw_sources: {}, verification_evidence: ve, ...extra });
const lexinRegistered = { Lexin: { status: 'done', found: true, registered_entry: true, evidence: { senses: [] } } };

test('R6: a registered unit without explanation keeps the NAOB synonym meaning as a hint', () => {
  const c = JSON.parse(expressionContext(row(lexinRegistered, { naob_synonym_roots: root })));
  assert.equal(c.no_definition, true);
  assert.deepEqual(c.sources, [{ provider: 'Lexin' }]);               // the confirmation stays the source
  assert.equal(c.synonym_hints[0].root_lemma, 'meddele');
  assert.ok(c.translation_constraints.some((x: string) => /synonym of «meddele» \(verb\) \[NAOB: gi melding om\]/.test(x)));
});
test('R6: no other confirmation -> the synonym link is the support, exactly as before', () => {
  const c = JSON.parse(expressionContext(row({}, { naob_synonym_roots: root })));
  assert.equal(c.sources[0].relation, 'synonym'); assert.equal(c.synonym_hints, undefined);
});
test('R6: a registered unit without a synonym link: context unchanged', () => {
  const c = JSON.parse(expressionContext(row(lexinRegistered)));
  assert.equal(c.synonym_hints, undefined);
  assert.equal(c.translation_constraints.some((x: string) => /synonym of/.test(x)), false);
});
test('R6: a Lexin entry of the unit explained only in Ukrainian is a record (not "≈")', () => {
  const ve = { Lexin: { status: 'done', found: true, registered_entry: true, evidence: { senses: [{ source: 'Lexin', kind: 'entry',
    entry_id: '901', sense_id: '901', lemma: L, pos: 'expression', definition: '', definition_uk: 'повідомити когось', translation_uk: null, examples: [] }] } } };
  const c = JSON.parse(expressionContext(row(ve)));
  assert.equal(c.no_definition, undefined);
  assert.deepEqual(c.definitions, ['uk: повідомити когось']);
  assert.equal(c.senses[0].ref, 'lexin:901');
});
test('R7: Lexin records with a Lexin Ukrainian translation beat a Wiktionary page excerpt', () => {
  const r = chooseFallbackSource({ wiktionarySenses: null, wiktionaryExcerpt: 'Wiktionary (norsk, verb): ...',
    lexinSenses: 'Lexin (verb): sense lexin:5 (pol-1): gi opp; Lexin uk translation: здаватися', lexinExcerpt: 'Lexin (verb): E-def: x' });
  assert.equal(r.step, 'lexin'); assert.equal(r.reason, 'lexin_records_with_uk'); assert.equal(r.structured, true);
  assert.deepEqual(r.available, ['wiktionaryExcerpt', 'lexinSenses', 'lexinExcerpt']);
});
test('R7: Wiktionary sense records before Lexin records without Ukrainian; any record before an excerpt', () => {
  assert.equal(chooseFallbackSource({ wiktionarySenses: 'Wiktionary (verb): sense wiktionary:verb:1: a', wiktionaryExcerpt: 'x',
    lexinSenses: 'Lexin (verb): sense lexin:5: b', lexinExcerpt: null }).reason, 'wiktionary_sense_records');
  assert.equal(chooseFallbackSource({ wiktionarySenses: null, wiktionaryExcerpt: 'Wiktionary (norsk, verb): ...',
    lexinSenses: 'Lexin (verb): sense lexin:5: b', lexinExcerpt: null }).reason, 'lexin_records');
});
test('R7: only excerpts -> the order of before (Wiktionary, then Lexin); nothing -> none', () => {
  assert.equal(chooseFallbackSource({ wiktionarySenses: null, wiktionaryExcerpt: 'w', lexinSenses: null, lexinExcerpt: 'l' }).reason, 'wiktionary_excerpt');
  assert.equal(chooseFallbackSource({ wiktionarySenses: null, wiktionaryExcerpt: null, lexinSenses: null, lexinExcerpt: 'l' }).step, 'lexin');
  assert.equal(chooseFallbackSource({ wiktionarySenses: null, wiktionaryExcerpt: null, lexinSenses: null, lexinExcerpt: null }).step, 'none');
});
