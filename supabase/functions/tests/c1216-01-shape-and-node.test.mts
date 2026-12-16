// C-1216-01: (1) an old translation in the earlier shape of one explanation goes to the review; (2) one NAOB node under two
// addresses is one candidate; (3) an answer in the wrong alphabet is refused by code.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1216-01-shape-and-node.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisContinuity, oldFactKey, currentFactKey } from '../ai-enrichment-worker/retire-policy.ts';
import { normalizeSenseAnswer, sourceSenseError } from '../ai-enrichment-worker/pos-sense-guard.ts';

const AT = '2026-12-10T18:00:00.000Z', M = ['translation_ua', 'translation_en'];
// Production 16.12.2026: headword, part of speech, native node and text of both addresses
const PAIRS = [
  ['sette pels', 'pels', 'pelsen', '53332953', 'pels', ['noun'], '[om pelsdyr] få skinn som egner seg til pelsverk'],
  ['sette ut en kurs', 'kurs_2', 'kursen', '57175742', 'kurs', ['noun'], 'trekke opp kurslinjen i et kart'],
  ['sette igjennom', 'igjennom', 'igjennom|gjennom_2', '52931607', 'igjennom', ['adverb', 'preposition'], 'tvinge frem på tross av hindringer; gjøre til virkelighet'],
] as [string, string, string, string, string, string[], string][];
const address = (slug: string, anchor: string) => ({ provider: 'NAOB', slug, anchor_id: anchor });
const context = (rows: [string, string, string][]) => ({ basis: 'expression', senses: rows.map(([slug, anchor, text], i) => ({ ref: `n${i}`, source: 'NAOB', definition: text, address: address(slug, anchor) })) });
const single = (slug: string, anchor: string, text: string) => ({ basis: 'expression', definitions: [text], sources: [address(slug, anchor)] });
const evidence = (c: unknown) => ({ review: { reviewed_at: AT, approved_proposal: { context: c, answer: {} } } });
const id = (headword: string, pos: string[], anchors: string[]) => ({ identity: { headword, pos_bases: pos, anchors, definitions: [] }, sha: 's' + headword, native_anchors: anchors });

for (const [name, a, b, node, head, pos, text] of PAIRS) test(`${name}: one node under ${a} and ${b} is one candidate, both addresses kept`, () => {
  for (const recorded of [true, false]) {   // the identity path and the content path
    const facts: any = { [currentFactKey(a)]: id(head, pos, [node]), [currentFactKey(b)]: id(head, pos, [node]), ...(recorded ? { [oldFactKey(a, AT)]: id(head, pos, [node]) } : {}) };
    const r: any = basisContinuity(evidence(single(a, node, text)), context([[a, node, text], [b, node, text]]), facts);
    assert.deepEqual([r.lost, r.mode], [false, recorded ? 'identity' : 'content'], JSON.stringify(r));
    assert.deepEqual(r.evidence.same_node_addresses.map((x: any) => x.slug), [a, b]);
  }
});
test('different nodes with the same text stay separate candidates', () => {
  const t = 'samme forklaring', facts: any = { [currentFactKey('a_1')]: id('a', ['noun'], ['1', '2']), [currentFactKey('a_2')]: id('a', ['noun'], ['1', '2']) };
  const gone: any = basisContinuity(evidence(single('a_1', '1', t)), context([['a_2', '2', t]]), facts);
  assert.equal(gone.reason, 'other_source', 'the text alone proves nothing');
  const r: any = basisContinuity(evidence(single('a_1', '1', t)), context([['a_1', '1', t], ['a_2', '2', t]]), facts);
  assert.equal(r.lost, false); assert.equal(r.evidence.same_node_addresses, undefined, 'only the own node, nothing joined');
});
test('one node, but the text or the article identity differs or is incomplete -> still ambiguous or lost', () => {
  const t = 'samme forklaring';
  const run = (second: any, text2 = t) => basisContinuity(evidence(single('a_1', '1', t)), context([['a_1', '1', t], ['a_2', '1', text2]]),
    { [currentFactKey('a_1')]: id('a', ['noun'], ['1']), [currentFactKey('a_2')]: second, [oldFactKey('a_1', AT)]: undefined } as any);
  assert.equal(run(id('a', ['verb'], ['1'])).reason, 'ambiguous_candidates', 'another part of speech');
  assert.equal(run({ ...id('a', [], ['1']) }).reason, 'ambiguous_candidates', 'part of speech unknown');
  assert.equal((run(id('b', ['noun'], ['1'])) as any).evidence.same_node_addresses, undefined, 'another headword is not joined');
  assert.equal((run(id('a', ['noun'], ['1']), 'noe annet') as any).evidence.same_node_addresses, undefined, 'another text is not joined');
  const twice = basisContinuity(evidence(single('a_1', '1', t)), { basis: 'expression', senses: [0, 1].map((i) => ({ ref: `n${i}`, definition: t, address: { ...address('a_1', '1'), position: i } })) },
    { [currentFactKey('a_1')]: id('a', ['noun'], ['1']) } as any) as any;
  assert.equal(twice.evidence.same_node_addresses, undefined, 'one address is never joined with itself');
});

const ob = (text: string) => JSON.stringify({ basis: 'expression', lemma: 'x', pos: 'expression', definitions: [text], sources: [{ provider: 'Ordbokene', dictionary: 'bm', article_id: '9' }] });
const ask = (answer: any, missing = M) => sourceSenseError({ ref: 0, lemma: 'x', pos: 'expression', context: ob('a; b'), missing, answer } as any);
test('the live refusals of job c908cebb are not refused by code any more', () => {
  for (const answer of [{ kept_translation: true, translation_ua: ['марнотратно витрачати'], translation_en: ['spend recklessly'], sense_refs: ['ordbokene:105574:e70ec6cc'] },
    { kept_translation: true, translation_ua: ['не при своєму розумі', 'навіжений'], translation_en: ["out of one's mind", 'silly, disturbed'], sense_refs: ['o:1', 'o:2'] },
    { translation_ua: ['не дуже захоплюватися', 'не любити'], translation_en: ['not be very enthusiastic about', 'dislike'], sense_refs: ['ee5030f4-c53f-4ab1-9f65-e6846a202d70'] }]) {
    assert.ok(ask(answer), 'refused as it was'); assert.equal(ask(normalizeSenseAnswer(ob('a; b'), M, answer)), null);
  }
});
test('alphabet: refused before a paid review; names and abbreviations pass', () => {
  assert.equal(ask({ translation_ua: ['dominate the market'], translation_en: ['dominate the market'] }), 'AI_NO_TRANSLATION_RETURNED');
  assert.equal(ask({ translation_ua: ['ринок'], translation_en: ['ринок'] }), 'AI_NO_TRANSLATION_RETURNED');
  for (const uk of ['HTML', 'Windows', 'файл HTML']) assert.equal(ask({ translation_ua: [uk], translation_en: ['x'] }), null, uk);
  const ex = { translation_ua: ['вийти'], translation_en: ['x'], example_nb: 'Економіка пішла не за планом.', example_translation_ua: 'Так.' };
  assert.equal(ask(ex, [...M, 'example']), 'AI_EXAMPLE_REVIEW_REJECTED'); assert.equal(ask(ex, ['example']), 'AI_REQUESTED_EXAMPLE_MISSING');
});
