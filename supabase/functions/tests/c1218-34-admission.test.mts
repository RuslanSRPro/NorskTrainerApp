// C-1218-34 (D124-a2.2, step A): the admission of a meaning after the vote. The reviewer reproduced on the code, without a model (18.12):
// (1) one meaning named a construction by all three answers was one_confirmed (ta med); (2) «ta med» / «ta med seg» / «ta med noen» -
// no name of two answers - became a free meaning to step B; (3) example_backed passed two meanings with the same example №0 and three
// answers that named three different examples; (4) uses without a translation [0] / [0,1] / [1] were joined into one use. Each test fails
// on the code of C-1218-33.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { partitionDecision, publicationState, type PartitionAnswer, type PartitionVote, type PartitionDecision } from '../_shared/sense-partition.ts';
import { evidenceSizes } from '../ai-review-experiment/lexin-partition.ts';

const ev = (examples: number[], explanation: number[] = []) => ({ examples, explanation });
const S = { examples: 3, explanation: 2 };
const run = (v: PartitionVote[], uk: number, en: number, sizes = S) => { const d = partitionDecision(v, uk, en, sizes); return { d, p: publicationState(v, d) }; };

test('(1) a construction is checked whatever the number of meanings (ta med: one meaning, three answers)', () => {
  const ta: PartitionAnswer = { senses: [{ uk: [0, 1, 2], en: [0], evidence: ev([0, 1]), construction: 'ta med' }] };
  const { p } = run([ta, ta, ta], 3, 1);
  assert.deepEqual(p, { group: 'construction_bound', senses: ['construction'] }, 'not one_confirmed: the variants are not a free sense of «ta»');
  // with an exclusion too (before: unconfirmed, the construction got lost)
  const tx: PartitionAnswer = { senses: [{ uk: [0, 1], en: [0], evidence: ev([0]), construction: 'ta med' }], excluded: [{ uk: 2, reason: 'unsuitable' }] };
  assert.equal(run([tx, tx, tx], 3, 1).p.group, 'construction_bound');
  // a free single meaning stays one_confirmed (nothing that worked is lost)
  const one: PartitionAnswer = { senses: [{ uk: [0, 1, 2], en: [0], evidence: ev([0]) }] };
  assert.deepEqual(run([one, one, one], 3, 1).p, { group: 'one_confirmed', senses: ['candidate'] });
});

test('(2) the fact of a construction and its name are voted apart; differing names are never a free use', () => {
  const m = (c: string | null): PartitionAnswer => ({ senses: [{ uk: [0, 1], en: [0], evidence: ev([0]) }, { uk: [2], en: [], evidence: ev([1]), construction: c }] });
  const names = run([m('ta med'), m('ta med seg'), m('ta med noen')], 3, 1);
  assert.equal(names.d.senses[1].construction_state, 'unnamed'); assert.equal(names.d.senses[1].construction, null);
  assert.deepEqual(names.p, { group: 'split_confirmed', senses: ['to_step_b', 'construction_unnamed'] });
  // two equal names after normalising -> named (brackets and case aside)
  const named = run([m('Ta med (seg)'), m('ta med seg'), m('ta med noen')], 3, 1);
  assert.equal(named.d.senses[1].construction, 'ta med seg'); assert.deepEqual(named.p.senses, ['to_step_b', 'construction']);
  // some answers only -> the basis is checked
  const part = run([m('ta med'), m('ta med'), m(null)], 3, 1);
  assert.equal(part.d.senses[1].construction_state, 'disputed'); assert.deepEqual(part.p.senses, ['to_step_b', 'construction_check']);
  const free = run([m(null), m(null), m(null)], 3, 1);
  assert.equal(free.d.senses[1].construction_state, 'free'); assert.deepEqual(free.p.senses, ['to_step_b', 'to_step_b']);
});

test('(3) an own example: votes for each example; a shared example is checked; different examples prove nothing', () => {
  const two = (a: number[], b: number[]): PartitionAnswer => ({ senses: [{ uk: [0], en: [], evidence: ev(a) }, { uk: [1], en: [], evidence: ev(b) }] });
  // A: №0 for both meanings in all three answers
  const shared = run([two([0], [0]), two([0], [0]), two([0], [0])], 2, 1);
  assert.deepEqual(shared.d.senses.map((s) => s.example_state), ['shared', 'shared']);
  assert.deepEqual(shared.p.senses, ['example_check', 'example_check']);
  // B: №0 / №1 / №2 - every answer named an example, no example has 2 votes
  const scattered = run([two([0], [0]), two([1], [1]), two([2], [2])], 2, 1);
  assert.deepEqual(scattered.d.senses.map((s) => s.example_state), ['unagreed', 'unagreed']);
  assert.deepEqual(scattered.p.senses, ['candidate_no_example', 'candidate_no_example']);
  // the reviewer's table: №0 3:0, №1 0:3, №2 2:1 -> both own; №2 supports the first only
  const table = run([two([0, 2], [1]), two([0, 2], [1, 2]), two([0], [1])], 2, 1);
  assert.deepEqual(table.d.senses.map((s) => s.own_examples), [[0, 2], [1]]);
  assert.deepEqual(table.d.senses[0].example_support, [{ example: 0, votes: 3 }, { example: 2, votes: 2 }]);
  assert.deepEqual(table.p.senses, ['to_step_b', 'to_step_b']);
  // one sentence for two uses is not forbidden: a meaning with another own example still goes on
  const mixed = run([two([0, 1], [0]), two([0, 1], [0]), two([1], [0])], 2, 1);
  assert.deepEqual(mixed.d.senses.map((s) => s.example_state), ['own', 'shared']); assert.deepEqual(mixed.p.senses, ['to_step_b', 'example_check']);
});

test('(3b) a repeated Norwegian sentence is one example (og: the same sentence with and without a translation)', () => {
  const c: any = { id: 'og', input: { lemma: 'og', pos: 'conj', uk: ['i', 'й', 'та'], en: ['and'], explanation_uk: 'сполучник',
    examples: [{ nb: 'du og jeg', uk: 'ти і я' }, { nb: 'Du og  jeg', uk: null }, { nb: 'brød og smør', uk: null }] } };
  const sz = evidenceSizes(c); assert.deepEqual(sz.example_alias, [0, 0, 2]);
  const two = (a: number[], b: number[]): PartitionAnswer => ({ senses: [{ uk: [0], en: [], evidence: ev(a) }, { uk: [1, 2], en: [0], evidence: ev(b) }] });
  // №0 for one meaning, its repeat №1 for the other: one sentence in two meanings - checked, not two own examples
  const d = partitionDecision([two([0], [1]), two([0], [1]), two([0], [1])], 3, 1, sz);
  assert.deepEqual(d.senses.map((s) => s.example_state), ['shared', 'shared']);
  // and a repeat does not add a vote: №0 by one answer + №1 by another = one example, 2 votes (the same sentence), not two of one vote
  const v = partitionDecision([two([0], [2]), two([1], [2]), two([2], [0])], 3, 1, sz);
  assert.deepEqual(v.senses[0].example_support, [{ example: 0, votes: 2 }, { example: 2, votes: 1 }]);
});

test('(3c) a stored decision without the states of C-1218-34 proves nothing', () => {
  const old: PartitionDecision = { decision: 'partitioned', senses: [{ uk: [0], en: [0], en_agreed: true, example_backed: true }, { uk: [1], en: [], en_agreed: true, example_backed: true }],
    excluded: [], ambiguous: [], unresolved: [], unstable: false, incomplete: false, protocol_errors: [], blocked_by_insufficient: false };
  const a: PartitionAnswer = { senses: [{ uk: [0], en: [0], evidence: ev([0]) }, { uk: [1], en: [], evidence: ev([1]) }] };
  assert.deepEqual(publicationState([a, a, a], old).senses, ['construction_check', 'construction_check']);
});

test('(4) uses without a translation joined only through a third item are a chain, checked before any completion', () => {
  const u = (ex: number[]): PartitionAnswer => ({ senses: [{ uk: [0, 1], en: [0], evidence: ev([2]) }], unresolved: [{ evidence: ev(ex), reason: 'no_matching_translation' }] });
  const chain = partitionDecision([u([0]), u([0, 1]), u([1])], 2, 1, S).unresolved;
  assert.equal(chain.length, 1); assert.equal(chain[0].linked, 'chain'); assert.equal(chain[0].needs_check, true);
  const direct = partitionDecision([u([0]), u([0, 1]), u([0])], 2, 1, S).unresolved;
  assert.equal(direct[0].linked, 'direct'); assert.equal(direct[0].needs_check, false);
  const conflict = partitionDecision([u([0]), { ...u([0]), unresolved: [{ evidence: ev([0]), reason: 'in_other_group' }] }, u([0])], 2, 1, S).unresolved;
  assert.equal(conflict[0].reason, 'conflict'); assert.equal(conflict[0].needs_check, true);
});
