// C-1207-16 (decided 09.12.2026): an unknown sense reference is dropped ONLY when nothing can be chosen - exactly one own
// explanation addressed to one source, no senses offered, no no_definition / unconfirmed / usage-only basis, one
// translation per language. The dropped reference is kept (ignored_sense_refs) and hidden from the reviewer; anything
// else keeps the refusal AI_SENSE_REF_UNKNOWN.
// Run: node --experimental-transform-types --test supabase/functions/tests/c1207-16-sense-ref.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { normalizeSenseAnswer, sourceSenseError, singleAddressedExplanation } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { reviewInputForModel } from '../ai-enrichment-worker/review-risk.ts';

const M = ['translation_ua', 'translation_en', 'example'];
// the context of job 4bde3706: one NAOB explanation, node 62078163, no senses
const base = { basis: 'expression', expression_id: 'a7a3374e', lemma: 'som et tent lys', pos: 'expression',
  definitions: ['rett i ryggen og konsentrert, spent og ivrig'], examples: [],
  sources: [{ provider: 'NAOB', slug: 'lys_1', anchor_id: '62078163', context: null }], translation_constraints: [] };
const answer = { lemma: 'som et tent lys', translation_ua: ['уважний і захоплений'], translation_en: ['attentive and eager'],
  sense_refs: ['62078163'], example_nb: 'Elevene satt som et tent lys.', example_translation_ua: 'Учні сиділи уважно.',
  example_highlights_nb: ['som et tent lys'], example_highlights_uk: ['уважно'] };
const check = (ctx: any, a: any) => sourceSenseError({ ref: 0, lemma: ctx.lemma, pos: ctx.pos, context: JSON.stringify(ctx), missing: M, answer: a } as any);

test('before: the refusal of job 4bde3706 is reproduced', () => {
  assert.equal(check(base, answer), 'AI_SENSE_REF_UNKNOWN');
});

test('one addressed explanation, nothing to choose: the reference is dropped, recorded, the answer goes on', () => {
  const out = normalizeSenseAnswer(JSON.stringify(base), M, answer);
  assert.deepEqual(out.ignored_sense_refs, ['62078163']);
  assert.equal(out.sense_refs, undefined);
  assert.ok(out.normalized_by.includes('unknown_sense_ref_dropped_single_explanation'));
  assert.notEqual(check(base, out), 'AI_SENSE_REF_UNKNOWN');
  // the reviewer does not see the dropped reference
  assert.equal((reviewInputForModel({ missing: M, answer: out }) as any).answer.ignored_sense_refs, undefined);
});

test('every other case keeps the refusal', () => {
  const cases: Array<[string, any, any]> = [
    ['no_definition', { ...base, definitions: [], no_definition: true }, answer],
    ['unconfirmed unit', { ...base, unconfirmed_unit: true }, answer],
    ['two explanations', { ...base, definitions: ['a', 'b'] }, answer],
    ['two sources of different nodes', { ...base, sources: [base.sources[0], { provider: 'NAOB', slug: 'lyset', anchor_id: '1' }] }, answer],
    ['a source without an address', { ...base, sources: [{ provider: 'NAOB', slug: 'lys_1' }] }, answer],
    ['senses offered', { ...base, senses: [{ ref: 'naob:lys_1:x', definition: 'a', address: base.sources[0] }, { ref: 'naob:lys_1:y', definition: 'b', address: base.sources[0] }] }, answer],
  ];
  for (const [name, ctx, a] of cases) {
    const out = normalizeSenseAnswer(JSON.stringify(ctx), M, a);
    assert.equal(out.ignored_sense_refs, undefined, name);
  }
  // C-1216-01: two translations named for ONE explanation: cut to the main one, then its unknown reference is dropped too
  const two = { ...answer, translation_ua: ['a', 'b'], translation_en: ['c', 'd'], sense_refs: ['x', 'y'] };
  const cut = normalizeSenseAnswer(JSON.stringify(base), M, two);
  assert.deepEqual([cut.translation_ua, cut.translation_en, cut.ignored_sense_refs, cut.sense_refs], [['a'], ['c'], ['x'], undefined]);
  // the same source named twice (one node under two records) is still one address
  assert.equal(singleAddressedExplanation({ ...base, sources: [base.sources[0], { ...base.sources[0], via: 'reference' }] }), true);
});

test('Ordbøkene: one explanation of one article (its source records) is one address', () => {
  const ob = { ...base, sources: [{ provider: 'Ordbokene', dictionary: 'bm', article_id: '105467' },
    { provider: 'Ordbokene', dictionary: 'bm', article_id: '105467', candidate_id: 'c' }] };
  assert.equal(singleAddressedExplanation(ob), true);
  assert.equal(singleAddressedExplanation({ ...ob, sources: [ob.sources[0], { provider: 'Ordbokene', article_id: '9' }] }), false);
});
