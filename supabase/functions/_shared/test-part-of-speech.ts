// D10 16.11.2026 (C-1116-10, C-1116-14): node --experimental-strip-types test-part-of-speech.ts
// Since step 3b the server (verification pos-scope, AI source cascade, Lexin worker) uses this table too;
// the expected values are the server answers from before 3b, so a change of the table shows here.
import { basePos, basePosAnyToken, cardPos } from './part-of-speech.ts';
import { basePos as serverBasePos } from '../verification/adapters/pos-scope.ts';

let failed = 0;
const eq = (name: string, got: unknown, want: unknown) => {
  if (got !== want) { failed++; console.log(`FAIL ${name}: ${JSON.stringify(got)} != ${JSON.stringify(want)}`); }
};

const before: Record<string, string | null> = { adverb: 'adverb', verb: 'verb', noun: 'noun', noun_masculine: 'noun',
  noun_feminine: 'noun', noun_neuter: 'noun', pronoun: 'pronoun', adjective: 'adjective', preposition: 'preposition',
  unknown: null, expression: null, verbalsubstantiv: null, verb_expression: 'verb', phrasal_verb: null, Substantiv: 'noun',
  'subst.': 'noun', Adverb: 'adverb', adv: 'adverb', determiner: 'determiner', '': null, 'proper noun': 'proper_noun',
  interjeksjon: 'interjection' };
for (const [v, want] of Object.entries(before)) {
  eq(`shared: ${v}`, basePos(v), want);
  eq(`server: ${v}`, serverBasePos(v), want);
}

eq('adverb is not a verb', cardPos({ pos: 'adverb', type: 'adverb', category: 'adverb' }), 'adverb');
eq('adverb is not a verb (any word)', basePosAnyToken('adverb'), 'adverb');
eq('verbalsubstantiv is not a verb', basePos('verbalsubstantiv'), null);
eq('pronoun is not a noun', cardPos({ pos: 'pronoun' }), 'pronoun');
eq('verb', cardPos({ pos: 'verb' }), 'verb');
eq('noun from category', cardPos({ pos: '', category: 'noun_feminine' }), 'noun');
eq('expression', cardPos({ pos: 'expression' }), 'expression');
eq('unknown stays unknown', cardPos({ pos: 'unknown', category: 'unknown', type: 'unknown' }), null);
eq('empty', cardPos(null), null);
eq('Ukrainian label (Lexin)', basePos('прислівник'), 'adverb');
eq('any word', basePosAnyToken('uregelrett verb'), 'verb');

console.log(failed ? `${failed} FAILED` : 'all passed');
if (failed) process.exit(1);
