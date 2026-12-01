// C-1119-03: an expression whose record only points elsewhere («se glid») gets NAOB's explanation of the same
// expression from the article it points to; NAOB's own explanation counts when Ordbokene confirms the unit.
//   node --experimental-strip-types --test supabase/functions/tests/c1119-03.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext, needsNaobReferenceGlosses, naobReferenceDefinitions } from '../ai-enrichment-worker/expression-quality.ts';

const refRow = (extra: any = {}) => ({ id: 'e-1', lemma: 'gå i baklås', pos: 'expression',
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [
    { type: 'reference', naob_form: 'gå i baklås', slug: 'gå_1', gloss: 'se baklås' }] },
  verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: true } }, ...extra });
const glossRows = [
  { naob_slug: 'baklås', anchor_id: '7', expression_lemma: 'gå i baklås', gloss_text: 'sette seg fast og ikke la seg bevege eller åpne', gloss_type: 'direct', context_label: null },
  { naob_slug: 'baklås', anchor_id: '8', expression_lemma: 'gå i baklås', gloss_text: 'stoppe opp', gloss_type: 'direct', context_label: 'overført' },
];

test('reference-only record: the worker reads other articles', () => {
  assert.equal(needsNaobReferenceGlosses(refRow()), true);
  assert.equal(needsNaobReferenceGlosses({ lemma: 'x', raw_sources: { definition_preview: 'noe' } }), false);
  assert.equal(needsNaobReferenceGlosses({ lemma: 'gripe seg i det', raw_sources: { glosses: [
    { type: 'direct', naob_form: 'gripe seg i det', gloss: 'stanse seg' }] } }), false);
  assert.equal(needsNaobReferenceGlosses({ lemma: 'gå for', raw_sources: { glosses: [
    { type: 'direct', naob_form: 'gå for', gloss: 'se for' }] } }), true);
});

test('reference-only record + explanation on the target article -> ordinary context, not "≈"', () => {
  const c = JSON.parse(expressionContext(refRow({ naob_reference_glosses: glossRows })));
  assert.equal(c.no_definition, undefined);
  assert.deepEqual(c.definitions, ['sette seg fast og ikke la seg bevege eller åpne', '[overført] stoppe opp']);
  assert.equal(c.sources[0].via, 'reference');
  assert.equal(c.sources[0].slug, 'baklås');
});

test('reference-only record without an explanation elsewhere -> "≈" path as before', () => {
  const c = JSON.parse(expressionContext(refRow({ naob_reference_glosses: [] })));
  assert.equal(c.no_definition, true);
});

test('unit not confirmed -> explanations elsewhere are not used', () => {
  const row = refRow({ naob_reference_glosses: glossRows, verification_evidence: { NAOB: { status: 'done', whole_unit_match: false } } });
  (c => { assert.equal(c.unconfirmed_unit, true); assert.deepEqual(c.definitions, []); assert.deepEqual(c.sources, []); })(JSON.parse(expressionContext(row))); // C-1201-07: no throw - approximate path without any foreign explanation
});

test('only exactly this expression, never a reference, duplicates once, at most 4, unlabelled first', () => {
  const rows = [
    { naob_slug: 'for', anchor_id: '1', expression_lemma: 'gå for', gloss_text: 'gå uforstyrret av', gloss_type: 'direct', context_label: 'dialektalt' },
    { naob_slug: 'gå_2', anchor_id: '2', expression_lemma: 'gå for', gloss_text: 'se for', gloss_type: 'direct', context_label: 'sjømannsspråk' },
    { naob_slug: 'gå_2', anchor_id: '3', expression_lemma: 'gå for', gloss_text: 'velge; satse på; bestemme seg for', gloss_type: 'direct', context_label: null },
    { naob_slug: '(for)_3', anchor_id: '4', expression_lemma: 'gå for', gloss_text: 'gå uforstyrret av', gloss_type: 'direct', context_label: 'dialektalt' },
    { naob_slug: 'for', anchor_id: '5', expression_lemma: 'gå for seg', gloss_text: 'foregå', gloss_type: 'direct', context_label: null },
    { naob_slug: 'for', anchor_id: '6', expression_lemma: 'gå for', gloss_text: 'noe', gloss_type: 'reference', context_label: null },
  ];
  const d = naobReferenceDefinitions({ lemma: 'gå for', naob_reference_glosses: rows });
  assert.deepEqual(d.map((x) => x.gloss), ['velge; satse på; bestemme seg for', 'gå uforstyrret av']);
});

test('«vare og rekke»: NAOB explains it, Ordbokene confirms the unit -> NAOB explanation used', () => {
  const row = { id: 'e-2', lemma: 'vare og rekke', pos: 'expression',
    raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [
      { type: 'direct', naob_form: 'vare og rekke', slug: 'vare_1', gloss: 'vare lenge', anchor_id: '60199019' }] },
    verification_evidence: { Ordbokene: { status: 'done', whole_unit_match: true }, NAOB: { status: 'done', whole_unit_match: false } } };
  const c = JSON.parse(expressionContext(row));
  assert.deepEqual(c.definitions, ['vare lenge']);
  assert.equal(c.no_definition, undefined);
});

test('a raw NAOB gloss «se …» is not an explanation', () => {
  const row = { id: 'e-3', lemma: 'gå for', pos: 'expression',
    raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [
      { type: 'direct', naob_form: 'gå for', slug: 'gå_2', gloss: 'se for' }] },
    verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: true } } };
  assert.equal(JSON.parse(expressionContext(row)).no_definition, true);
});
