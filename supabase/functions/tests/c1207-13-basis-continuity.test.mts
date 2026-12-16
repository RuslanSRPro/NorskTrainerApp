// C-1207-13 (decided 08.12.2026): the continuity of the basis of the old SELECTED sense is proven by a verified NAOB article
// identity or by content - never by a bare node, an address or «a basis exists». Not proven -> AI_BASIS_LOST (the old
// translation kept, not re-checked, not retired). A proven continuity only admits the old translation to the review.
// The NAOB facts below are the answers of d10_naob_basis_identity_v1 (identity at the approval time / of today's publication).
// Run: node --experimental-transform-types --test supabase/functions/tests/c1207-13-basis-continuity.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext } from '../ai-enrichment-worker/expression-quality.ts';
import { basisContinuity, basisFactRequests, basisIdentityKey, basisLostOf, comparableExplanation, retireReasonOf,
  currentFactKey, oldFactKey } from '../ai-enrichment-worker/retire-policy.ts';

const TEXT = 'komme på avveie (i religiøs henseende); avvike fra den rette tro; jf. fare vill';
const AT = '2026-12-07T20:12:00.000Z';
const gloss = (slug: string, anchor: string | null, text: string, label: string | null = null) => ({ naob_slug: slug,
  anchor_id: anchor, expression_lemma: 'fare feil', gloss_type: 'direct', gloss_text: text, context_label: label });
const ctx = (glosses: unknown[]) => expressionContext({ id: '7a1081ef-f2fd-4ac1-b409-bb8d4312d319', lemma: 'fare feil',
  verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: false } },
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [] }, naob_reference_glosses: glosses });
const evidenceOf = (context: string, senseRefs?: string[], at: string | null = AT) => ({ review: { ...(at ? { reviewed_at: at } : {}),
  approved_proposal: { context: JSON.parse(context), answer: senseRefs ? { sense_refs: senseRefs } : {} } } });
const verb = (anchors: string[]) => ({ headword: 'fare', pos_bases: ['verb'], anchors, definitions: [] });
const noun = (anchors: string[]) => ({ headword: 'fare', pos_bases: ['noun'], anchors, definitions: [] });
// query 1065 A: fare_1 was the verb (node 58063553) on 07.12 20:09; since 08.12 17:33 the verb is fare_2
const facts1065: any = {
  [oldFactKey('fare_1', AT)]: { identity: verb(['58063553']), sha: '93d6c289def5' },
  [currentFactKey('fare_2')]: { identity: verb(['58063553']), sha: 'd6ec2a745ac0', native_anchors: ['58063553'] },
  [currentFactKey('fare_1')]: { identity: noun(['11111111']), sha: '14c489119018', native_anchors: ['11111111'] },
};
const old = ctx([gloss('fare_1', '58063553', TEXT)]);

test('keys and comparison: bracketed labels are kept, only spacing / case / edge punctuation normalized', () => {
  assert.equal(basisIdentityKey({ provider: 'NAOB', slug: 'fare_2', anchor_id: '58063553' }), 'naob#58063553');
  assert.equal(basisIdentityKey({ provider: 'Ordbokene', dictionary: 'bm', article_id: '105467', position: 2 }), 'ordbokene:bm#105467');
  assert.equal(comparableExplanation('  [religiøst]  Gå  bort. '), '[religiøst] gå bort');
  assert.notEqual(comparableExplanation('[religiøst] gå bort'), comparableExplanation('gå bort'));
});

test('the facts asked for: the old address at the approval time, today\'s addresses', () => {
  const req = basisFactRequests([{ evidence: evidenceOf(old) }], ctx([gloss('fare_2', '58063553', TEXT)]));
  assert.deepEqual(req.map((r) => r.k).sort(), [currentFactKey('fare_2'), oldFactKey('fare_1', AT)].sort());
});

test('fare feil (1065 A): renumbered fare_1 -> fare_2, the same verb article and node -> identity, the evidence is kept', () => {
  const r = basisContinuity(evidenceOf(old), ctx([gloss('fare_2', '58063553', TEXT)]), facts1065);
  assert.deepEqual([r.lost, r.mode], [false, 'identity']);
  assert.equal(r.evidence.old_identity_sha, '93d6c289def5');
  assert.equal((r.evidence.today as any).identity_sha, 'd6ec2a745ac0');
});

test('identity path: a new wording of the selected explanation is allowed', () => {
  assert.equal(basisContinuity(evidenceOf(old), ctx([gloss('fare_2', '58063553', 'komme på avveie; avvike fra den rette tro')]), facts1065).mode, 'identity');
});

test('the same node under another article (recorded identities contradict) -> article_conflict', () => {
  const f = { ...facts1065, [currentFactKey('fare_2')]: { identity: noun(['58063553']), sha: 'z', native_anchors: ['58063553'] } };
  assert.equal(basisContinuity(evidenceOf(old), ctx([gloss('fare_2', '58063553', TEXT)]), f).reason, 'article_conflict');
});

test('the same address with a substituted article -> article_conflict, also with the same text', () => {
  const f = { ...facts1065, [currentFactKey('fare_1')]: { identity: noun(['58063553']), sha: 'z', native_anchors: ['58063553'] } };
  assert.equal(basisContinuity(evidenceOf(old), ctx([gloss('fare_1', '58063553', TEXT)]), f).reason, 'article_conflict');
});

test('a node that is not native or not in today\'s identity is not verified -> lost', () => {
  const notNative = { ...facts1065, [currentFactKey('fare_2')]: { identity: verb(['58063553']), sha: 'y', native_anchors: [] } };
  assert.equal(basisContinuity(evidenceOf(old), ctx([gloss('fare_2', '58063553', TEXT)]), notNative).reason, 'node_not_verified_today');
  const notInArticle = { ...facts1065, [currentFactKey('fare_2')]: { identity: verb(['1']), sha: 'y', native_anchors: ['58063553'] } };
  assert.equal(basisContinuity(evidenceOf(old), ctx([gloss('fare_2', '58063553', TEXT)]), notInArticle).reason, 'node_not_verified_today');
  assert.equal(basisContinuity(evidenceOf(old), ctx([gloss('fare_2', '58063553', TEXT)]), {}).reason, 'node_not_verified_today');
});

test('the same address WITHOUT a node proves nothing, even with the same text', () => {
  assert.equal(basisContinuity(evidenceOf(ctx([gloss('fare_1', null, TEXT)])), ctx([gloss('fare_1', null, TEXT)]), facts1065).reason, 'naob_node_missing');
});

test('content path (no identity recorded at the approval): same native node + same explanation -> content', () => {
  const before = evidenceOf(old, undefined, '2026-11-20T10:00:00Z');   // no identity recorded then
  const r = basisContinuity(before, ctx([gloss('fare_2', '58063553', TEXT)]), facts1065);
  assert.deepEqual([r.lost, r.mode, r.evidence.old_identity], [false, 'content', 'not_recorded']);
});

test('content path: another wording, another label or another headword is not proven', () => {
  const before = evidenceOf(old, undefined, '2026-11-20T10:00:00Z');
  assert.equal(basisContinuity(before, ctx([gloss('fare_2', '58063553', 'komme på avveie')]), facts1065).reason, 'explanation_differs');
  const labelled = evidenceOf(ctx([gloss('fare_1', '58063553', TEXT, 'religiøst')]), undefined, '2026-11-20T10:00:00Z');
  assert.equal(basisContinuity(labelled, ctx([gloss('fare_2', '58063553', TEXT)]), facts1065).reason, 'explanation_differs');
  const otherHead = { ...facts1065, [currentFactKey('fare_2')]: { identity: { ...verb(['58063553']), headword: 'farlig' }, sha: 'y', native_anchors: ['58063553'] } };
  assert.equal(basisContinuity(before, ctx([gloss('fare_2', '58063553', TEXT)]), otherHead).reason, 'article_headword_differs');
});

test('several matching candidates -> not proven, unless it is one node under two addresses (C-1216-01)', () => {
  const before = evidenceOf(old, undefined, '2026-11-20T10:00:00Z');
  const f = { ...facts1065, [currentFactKey('fare_3')]: { identity: verb(['58063553']), sha: 'w', native_anchors: ['58063553'] } };
  const today = ctx([gloss('fare_2', '58063553', TEXT), gloss('fare_3', '58063553', TEXT, 'x')]);
  // the second record carries a label, so the texts differ: one match -> content
  assert.equal(basisContinuity(before, today, f).mode, 'content');
  const twice = JSON.stringify({ basis: 'expression', definitions: [TEXT], sources: [
    { provider: 'NAOB', slug: 'fare_2', anchor_id: '58063553' }, { provider: 'NAOB', slug: 'fare_3', anchor_id: '58063553' }] });
  // C-1216-01: one native node, one text, the same headword and part of speech under two addresses = one candidate ...
  assert.equal((basisContinuity(before, twice, f) as any).evidence.same_node_addresses?.length, 2);
  // ... without a complete identity of the second address it is not proven, as before
  const unknown = { ...f, [currentFactKey('fare_3')]: { identity: { ...verb(['58063553']), pos_bases: [] }, sha: 'w', native_anchors: ['58063553'] } };
  assert.equal(basisContinuity(before, twice, unknown).reason, 'ambiguous_candidates');
});

test('the same article, the selected sense gone while another stays -> lost (old kept, not confirmed)', () => {
  const two = ctx([gloss('fare_1', '58063553', TEXT), gloss('fare_1', '58063554', 'gå seg vill', 'overført')]);
  const refs = JSON.parse(two).senses.map((s: any) => s.ref);
  const f = { ...facts1065, [oldFactKey('fare_1', AT)]: { identity: verb(['58063553', '58063554']), sha: '93d6' },
    [currentFactKey('fare_2')]: { identity: verb(['58063554']), sha: 'y', native_anchors: ['58063554'] } };
  const r = basisContinuity(evidenceOf(two, [refs[0]]), ctx([gloss('fare_2', '58063554', 'gå seg vill', 'overført')]), f);
  assert.deepEqual([r.lost, r.reason], [true, 'other_source']);
  const candidate = { kind: 'expression', selectedContext: ctx([gloss('fare_2', '58063554', 'gå seg vill', 'overført')]), basisFacts: f,
    g7Old: { rows: [{ evidence: evidenceOf(two, [refs[0]]) }], code: 'AI_POS_SENSE_REVIEW_REJECTED' },
    qualityDiagnostic: { sense_diagnostic: { refusal: { code: 'NOT_A_FIXED_EXPRESSION' } } } };
  assert.equal(retireReasonOf(candidate, 'AI_POS_SENSE_REVIEW_REJECTED'), null, 'not retired');
  // the sense that stays was the selected one -> identity
  assert.equal(basisContinuity(evidenceOf(two, [refs[1]]), ctx([gloss('fare_2', '58063554', 'gå seg vill', 'overført')]), f).mode, 'identity');
});

test('identity path, several explanations under the node: only the one with the same text, else not proven', () => {
  const today = ctx([gloss('fare_2', '58063553', TEXT), gloss('fare_2', '58063553', 'reise i feil retning', 'konkret')]);
  const two = { ...facts1065 };
  const sameText = basisContinuity(evidenceOf(old), today, two);
  // both records are verified and proven; the one with the same text decides
  assert.equal(sameText.mode, 'identity');
  const reworded = ctx([gloss('fare_2', '58063553', 'avvike fra troen'), gloss('fare_2', '58063553', 'reise i feil retning', 'konkret')]);
  assert.equal(basisContinuity(evidenceOf(old), reworded, two).reason, 'ambiguous_candidates');
});

const ob = (article: string, defs: string[], extra: Record<string, unknown> = {}) => JSON.stringify({ basis: 'expression',
  definitions: defs, sources: [{ provider: 'Ordbokene', dictionary: 'bm', article_id: article }],
  ...(defs.length > 1 ? { senses: defs.map((d, i) => ({ ref: `ordbokene:${article}:${i}`, source: 'Ordbokene', definition: d,
    address: { provider: 'Ordbokene', dictionary: 'bm', article_id: article, position: i + 1 } })) } : {}), ...extra });

test('Ordbøkene: the same article and the same explanation -> content; one sense then and now with another text -> lost', () => {
  assert.equal(basisContinuity(evidenceOf(ob('105467', ['bøyning med vokalskifte'])), ob('105467', ['bøyning  med vokalskifte.'])).mode, 'content');
  assert.equal(basisContinuity(evidenceOf(ob('105467', ['bøyning med vokalskifte'])), ob('105467', ['bøyning med omlyd'])).reason, 'explanation_differs');
  assert.equal(basisContinuity(evidenceOf(ob('105467', ['bøyning med vokalskifte'])), ob('105468', ['bøyning med vokalskifte'])).reason, 'other_source');
});

test('Ordbøkene, several senses: the selected one gone while others stay -> lost; not named -> unaddressed', () => {
  const before = ob('9', ['første betydning', 'andre betydning']);
  assert.equal(basisContinuity(evidenceOf(before, ['ordbokene:9:0']), ob('9', ['andre betydning', 'tredje betydning'])).reason, 'explanation_differs');
  assert.equal(basisContinuity(evidenceOf(before, ['ordbokene:9:1']), ob('9', ['andre betydning', 'tredje betydning'])).mode, 'content');
  assert.equal(basisContinuity(evidenceOf(before), ob('9', ['første betydning', 'andre betydning'])).reason, 'selected_sense_unaddressed');
});

test('a hint counts only with the addressed selected sense and its explanation', () => {
  const before = evidenceOf(ob('9', ['første betydning']));
  const withHint = (definition: string) => JSON.stringify({ basis: 'expression', definitions: ['NAOB sin forklaring'],
    sources: [{ provider: 'NAOB', slug: 'x_1', anchor_id: '1' }],
    hint_definitions: [{ provider: 'Ordbokene', definition, address: { provider: 'Ordbokene', dictionary: 'bm', article_id: '9', position: 1 } }] });
  assert.equal(basisContinuity(before, withHint('første betydning')).mode, 'content');
  assert.equal(basisContinuity(before, withHint('noe annet')).reason, 'explanation_differs');
  assert.equal(basisContinuity(before, withHint('')).reason, 'other_source');   // a mention without the explanation
});

test('no basis today (a hint alone is none); never a basis; word contexts unchanged', () => {
  const hintOnly = JSON.stringify({ basis: 'expression', definitions: [], no_definition: true,
    hint_definitions: [{ provider: 'NAOB', definition: TEXT, address: { provider: 'NAOB', slug: 'fare_2', anchor_id: '58063553' } }] });
  assert.equal(basisContinuity(evidenceOf(old), hintOnly, facts1065).reason, 'no_basis_today');
  assert.equal(basisContinuity({}, ctx([])).lost, false);
  const word = (article: string) => JSON.stringify({ article_id: article, definitions: ['x'], senses: [{ sense_id: '1', definition: 'x' }] });
  assert.equal(basisLostOf({ selectedContext: word('2') }, [{ evidence: { review: { approved_proposal: { context: JSON.parse(word('1')) } } } }]), false);
});
