// C-1218-33: the check of C-1218-32 (18.12.2026). (1) What a step A decision allows: a failure to prove a split is no proof of synonymy;
// a new sense goes on only with three equal answers, its own Norwegian example and no construction. (2) A use without a translation is
// matched by shared evidence, and differing reasons give «conflict», never a generation. (3) The evidence of a sense survives the vote.
// (4) The explanation is shown whole and in fragments (commas outside brackets), a fragment proves nothing. (5) A construction is named.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { partitionDecision, publicationState, type PartitionAnswer } from '../_shared/sense-partition.ts';
import { explanationFragments, partitionPrompt, partitionFromAnswer, partitionSchema, type PartitionCase } from '../ai-review-experiment/lexin-partition.ts';

const ev = (examples: number[], explanation: number[] = []) => ({ examples, explanation });
const S = { examples: 3, explanation: 3 };

test('(1) publication: three equal answers; own example; no construction; else the card keeps its position', () => {
  // ting: all three merged «річ, штука, справа» -> one_confirmed is allowed only when the answers are unanimous AND complete
  const one: PartitionAnswer = { senses: [{ uk: [0, 1, 2], en: [0, 1], evidence: ev([0]) }] };
  assert.equal(publicationState([one, one, one], partitionDecision([one, one, one], 3, 2, S)).group, 'one_confirmed');
  assert.equal(publicationState([one, one, 'failed'], partitionDecision([one, one, 'failed'], 3, 2, S)).group, 'unconfirmed', 'two of three: nothing proved');
  // lys: two meanings with their own examples -> both go on to step B
  const lys: PartitionAnswer = { senses: [{ uk: [0], en: [0], evidence: ev([0]) }, { uk: [1], en: [], evidence: ev([1]) }] };
  assert.deepEqual(publicationState([lys, lys, lys], partitionDecision([lys, lys, lys], 2, 1, S)), { group: 'split_confirmed', senses: ['to_step_b', 'to_step_b'] });
  // vekke: the second meaning rests on the explanation only -> a candidate until it has an example
  const vekke: PartitionAnswer = { senses: [{ uk: [0], en: [0], evidence: ev([0]) }, { uk: [1, 2], en: [], evidence: ev([], [0]) }] };
  assert.deepEqual(publicationState([vekke, vekke, vekke], partitionDecision([vekke, vekke, vekke], 3, 1, S)).senses, ['to_step_b', 'candidate_no_example']);
  // støtte: «støtte opp under» -> the construction goes to the expression mechanism, not on the screen as a word sense
  const st: PartitionAnswer = { senses: [{ uk: [0, 1], en: [0], evidence: ev([0]) }, { uk: [2], en: [], evidence: ev([1]), construction: 'støtte opp under' }] };
  const dst = partitionDecision([st, st, st], 3, 1, S);
  assert.equal(dst.senses[1].construction, 'støtte opp under'); assert.deepEqual(publicationState([st, st, st], dst).senses, ['to_step_b', 'construction']);
  // rive: two right answers, the third lost a variant -> unconfirmed: the established link is kept as a candidate, not deleted
  const rive: PartitionAnswer = { senses: [{ uk: [0, 1], en: [0], evidence: ev([0]) }, { uk: [2], en: [], evidence: ev([1]) }] };
  const r = publicationState([rive, rive, 'failed'], partitionDecision([rive, rive, 'failed'], 3, 1, S));
  assert.deepEqual(r, { group: 'unconfirmed', senses: ['candidate', 'candidate'] });
});

test('(2) a use without a translation: matched by shared evidence; differing reasons give conflict', () => {
  const base = (u: PartitionAnswer['unresolved']): PartitionAnswer => ({ senses: [{ uk: [0, 1], en: [0], evidence: ev([0]) }], unresolved: u });
  const a = base([{ evidence: ev([2]), reason: 'no_matching_translation' }]);
  const b = base([{ evidence: ev([2], [1]), reason: 'in_other_group' }]);   // the same example, plus a fragment: the same use
  const d = partitionDecision([a, b, a], 2, 1, S);
  assert.deepEqual(d.unresolved, [{ evidence: ev([2], [1]), reason: 'conflict', linked: 'direct', needs_check: true }], 'it took the reason of the first answer');
  const c = base([{ evidence: ev([2], [1]), reason: 'no_matching_translation' }]);
  assert.deepEqual(partitionDecision([a, c, base([])], 2, 1, S).unresolved, [{ evidence: ev([2], [1]), reason: 'no_matching_translation', linked: 'direct', needs_check: false }], 'equal lists are no longer required');
  assert.deepEqual(partitionDecision([a, base([]), base([])], 2, 1, S).unresolved, [], 'one answer is not enough');
});

test('(3) the evidence of a sense survives the vote', () => {
  const a: PartitionAnswer = { senses: [{ uk: [0], en: [0], evidence: ev([0]) }, { uk: [1], en: [], evidence: ev([1]) }] };
  const b: PartitionAnswer = { senses: [{ uk: [0], en: [0], evidence: ev([0], [0]) }, { uk: [1], en: [], evidence: ev([1], [2]) }] };
  const d = partitionDecision([a, b, a], 2, 1, S);
  assert.deepEqual(d.senses.map((s) => s.evidence), [ev([0], [0]), ev([1], [2])]); assert.deepEqual(d.senses.map((s) => s.example_backed), [true, true]);
});

test('(4) the explanation: whole and in fragments, brackets kept', () => {
  assert.deepEqual(explanationFragments('предмет, діло'), ['предмет', 'діло'], 'ting: it was one part');
  assert.deepEqual(explanationFragments('піддаватися, прогинатися (і ламатися)'), ['піддаватися', 'прогинатися (і ламатися)']);
  assert.deepEqual(explanationFragments('бути ознакою (чого-небудь, когось); свідчити'), ['бути ознакою (чого-небудь, когось)', 'свідчити'], 'no cut inside brackets');
  const c: PartitionCase = { id: 'T', input: { lemma: 'ting', pos: 'noun', uk: ['річ', 'штука', 'справа'], en: ['thing', 'matter'], explanation_uk: 'предмет, діло', examples: [{ nb: 'en ting' }] } };
  const p = partitionPrompt(c);
  assert.match(p, /"explanation_whole":"предмет, діло"/); assert.match(p, /"explanation_fragments":\[\{"n":0,"text":"предмет"\},\{"n":1,"text":"діло"\}\]/);
  assert.match(p, /two\s+fragments are NOT two meanings by themselves/);
});

test('(5) the construction of a meaning is part of the answer', () => {
  const c: PartitionCase = { id: 'S', input: { lemma: 'støtte', pos: 'verb', uk: ['спиратися', 'підтвердити'], en: ['support'], explanation_uk: 'прихилятися',
    examples: [{ nb: 'støtte seg til veggen' }, { nb: 'hendelsene støttet opp under oppfatningen min' }] } };
  const sch: any = partitionSchema(); assert.deepEqual(Object.keys(sch.properties.meanings.items.properties).sort(), ['construction', 'en', 'evidence', 'uk']);
  const r = partitionFromAnswer(c, { meanings: [{ evidence: ev([0]), uk: [0], en: [0], construction: '' }, { evidence: ev([1]), uk: [1], en: [], construction: 'støtte opp under' }],
    unresolved: [], excluded: [], ambiguous: [], insufficient: 'none', reason: 'r' });
  assert.equal(r.protocol, null); assert.deepEqual(r.answer!.senses.map((s) => s.construction), [null, 'støtte opp under']);
});
