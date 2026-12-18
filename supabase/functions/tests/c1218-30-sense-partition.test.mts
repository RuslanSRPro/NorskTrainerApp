// C-1218-30: the check of C-1218-29 (18.12.2026): the same Ukrainian words no longer decide «one sense» in the code; the basis of
// the gender is part of the review input and of the key; the answers about a Lexin group are compared by sets, every variant is
// accounted for, and the Ukrainian partition, the English and the exclusions are voted separately; the Lexin worker names its
// version in every answer.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { gateCandidate, decisionKeys, reviewInput, type SenseEntry, type ReviewContext } from '../_shared/sense-candidates.ts';
import { partitionDecision, partitionError, type PartitionAnswer } from '../_shared/sense-partition.ts';

const ctx: ReviewContext = { rules: 'C-1218-03', lemma: 'rå', card_pos: 'adjective' };
const adj = (uk: string[], o: Partial<SenseEntry> = {}): SenseEntry =>
  ({ source: 'lexin', entry_id: 'lx:1', homograph: null, pos: 'adjective', gender: null, translations_uk: uk, translations_en: ['raw'], explanation_uk: 'x', examples: ['e'], ...o });

test('the same Ukrainian words go to the reviewer, marked for the display only', () => {
  assert.deepEqual(gateCandidate(adj(['сирий']), adj(['сирий'], { entry_id: 'lx:2', explanation_uk: 'вологий і холодний', translations_en: ['damp'] }), { context: ctx }),
    { decision: 'classify', display: 'same_words' }, 'rå: raw food / damp air - it gave same / same_words');
  const pairs = [{ variant: 'забувати', preferred_variant: 'забути' }];
  assert.deepEqual(gateCandidate(adj(['забути'], { pos: 'verb' }), adj(['забувати'], { pos: 'verb' }), { context: { ...ctx, card_pos: 'verb' }, aspectPairs: pairs }),
    { decision: 'same', reason: 'aspect_pair' }, 'a listed aspect pair stays one sense');
});

test('the basis of the gender is in the review input and in the key', () => {
  const a = adj(['курс'], { pos: 'noun', gender: 'm', gender_basis: 'definite_form' }), b = adj(['курси'], { pos: 'noun', gender: 'm', gender_basis: 'article' });
  const c = { ...ctx, card_pos: 'noun' };
  assert.equal(reviewInput(c, a, b).current.gender_basis, 'definite_form');
  assert.notEqual(decisionKeys(c, a, b).directed, decisionKeys(c, { ...a, gender_basis: 'article' }, b).directed);
});

// rive 36549, group 1: 0 рвати, 1 розривати, 2 розірвати, 3 порвати, 4 натерти, 5 натирати; English: 0 tear, 1 grate
const tear = (o: Partial<PartitionAnswer> = {}): PartitionAnswer => ({ senses: [{ uk: [0, 1, 2, 3], en: [0] }, { uk: [4, 5], en: [1] }], ...o });

test('answers are compared by sets: the order of senses and variants does not count', () => {
  const swapped: PartitionAnswer = { senses: [{ uk: [5, 4], en: [1] }, { uk: [3, 2, 1, 0], en: [0] }] };
  const other: PartitionAnswer = { senses: [{ uk: [0, 1, 2, 3, 4], en: [0] }, { uk: [5], en: [1] }] };
  const d = partitionDecision([tear(), swapped, other], 6, 2);
  assert.equal(d.decision, 'partitioned'); assert.equal(d.unstable, true, 'the third answer differs');
  assert.deepEqual(d.senses.map(({ uk, en, en_agreed }) => ({ uk, en, en_agreed })), [{ uk: [0, 1, 2, 3], en: [0], en_agreed: true }, { uk: [4, 5], en: [1], en_agreed: true }]);   // C-1218-33: senses carry their evidence too
  assert.equal(partitionDecision([tear(), other, { senses: [{ uk: [0, 1, 2, 3, 4, 5], en: [0, 1] }] }], 6, 2).decision, 'uncertain', 'three different partitions');
});

test('every variant is accounted for: lost, invented or doubled variants make the answer a protocol error, not a vote', () => {
  assert.match(partitionError({ senses: [{ uk: [0, 1, 2, 3], en: [0] }, { uk: [4], en: [1] }] }, 6, 2)!, /5 lost/);
  assert.match(partitionError({ senses: [{ uk: [0, 1, 2, 3, 9], en: [0] }, { uk: [4, 5], en: [1] }] }, 6, 2)!, /invented Ukrainian variant 9/);
  assert.match(partitionError({ senses: [{ uk: [0, 1, 2, 3], en: [0] }, { uk: [3, 4, 5], en: [1] }] }, 6, 2)!, /3 given twice/);
  assert.equal(partitionError({ senses: [{ uk: [0, 1, 2, 3], en: [0] }, { uk: [4, 5], en: [0] }] }, 6, 2), null, 'one English variant may serve two senses (fryse: freeze)');
  assert.match(partitionError({ senses: [{ uk: [0, 1, 2, 3], en: [7] }, { uk: [4, 5], en: [] }] }, 6, 2)!, /invented English variant 7/);
  assert.equal(partitionError({ senses: [{ uk: [0, 1, 2, 3], en: [0] }], excluded: [{ uk: 4, reason: 'unsuitable' }, { uk: 5, reason: 'unsuitable' }] }, 6, 2), null,
    'an excluded variant is accounted for, with its reason');
  const d = partitionDecision([tear(), { senses: [{ uk: [0], en: [] }] }, tear()], 6, 2);
  assert.equal(d.decision, 'partitioned'); assert.equal(d.incomplete, true); assert.equal(d.protocol_errors.length, 1);
  assert.equal(partitionDecision([tear(), 'failed', 'failed'], 6, 2).decision, 'too_few');
  assert.equal(partitionDecision(['failed', { senses: [] }, 'failed'], 6, 2).decision, 'failed');
});

test('the English and the exclusions are voted apart from the Ukrainian partition', () => {
  // lys 2710: 0 світло, 1 свічка; English: 0 light. Two answers agree on the partition, they differ on the English of «свічка»
  const a: PartitionAnswer = { senses: [{ uk: [0], en: [0] }, { uk: [1], en: [] }] };
  const b: PartitionAnswer = { senses: [{ uk: [1], en: [0] }, { uk: [0], en: [] }] };
  const d = partitionDecision([a, b, a], 2, 1);
  assert.equal(d.decision, 'partitioned', 'the Ukrainian partition stands');
  assert.deepEqual(d.senses.map(({ uk, en, en_agreed }) => ({ uk, en, en_agreed })), [{ uk: [0], en: [0], en_agreed: true }, { uk: [1], en: null, en_agreed: true }], '«свічка» has no English: null, not «light»');
  // English 0 light, 1 lamp: three different English for «світло» -> no English, never a guess
  const e = (en0: number[], en1: number[]): PartitionAnswer => ({ senses: [{ uk: [0], en: en0 }, { uk: [1], en: en1 }] });
  const split = partitionDecision([e([0], [1]), e([1], [0]), e([], [1])], 2, 2);
  assert.deepEqual(split.senses.map((s) => s.en_agreed), [false, true]);
  assert.equal(split.senses[0].en, null); assert.deepEqual(split.senses[1].en, [1]);
  const ex = (reason: any): PartitionAnswer => ({ senses: [{ uk: [0, 1], en: [0] }], excluded: [{ uk: 2, reason }] });
  assert.deepEqual(partitionDecision([ex('expression'), ex('unsuitable'), ex('expression')], 3, 1).excluded, [{ uk: 2, reason: 'expression' }]);
  assert.deepEqual(partitionDecision([ex('expression'), ex('unsuitable')], 3, 1).excluded, [{ uk: 2, reason: 'unclear' }]);
});

test('a claim of insufficient data stops the group: check_basis, not outvoted', () => {
  assert.equal(partitionDecision([tear(), tear(), tear({ insufficient: 'mixed_senses' })], 6, 2).decision, 'check_basis');
});

test('the Lexin worker names its version in every answer', async () => {
  (globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://test.invalid', SUPABASE_SERVICE_ROLE_KEY: 'test' } as any)[k];
  const mod = await import('../lexin-enrichment-worker/index.ts');
  const handler = (globalThis as any).__served;
  const r = await handler(new Request('https://test.invalid', { method: 'OPTIONS' }));
  assert.equal((await r.json()).worker_version, mod.LEXIN_WORKER_VERSION);
  assert.match(mod.LEXIN_WORKER_VERSION, /^C-\d{4}-\d+$/, 'a package number (C-1218-31 since the idiom fix)');
});
