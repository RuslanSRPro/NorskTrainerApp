// C-1218-24: the code decides the facts about a candidate sense before the model; three answers become one decision; no payment twice.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { gateCandidate, votesDecision, decisionKeys, reusable, brokenTranslation } from '../_shared/sense-candidates.ts';
// C-1218-25: the entries carry their morphology, the context is required (see c1218-25 for the cases without it)
const e = (t: string[], d: string | null = 'толкування', x: string[] = ['eksempel'], h: number | null = null) => ({ source: 'lexin', homograph: h, pos: 'noun', gender: 'm', translations_uk: t, explanation_uk: d, examples: x });
const C = { context: { rules: 'C-1218-03', lemma: 'x', card_pos: 'noun' } };
const B = { context: { ...C.context, otherBasis: { key: 'ob:bm:1:1' } } };

test('gate: what the data proves is decided by the code, the rest goes to the model', () => {
  // sak (C-1218-23 L39): no explanation, no example -> insufficient, the model is not asked (it said «independent» 2 of 3)
  assert.deepEqual(gateCandidate(e(['справа']), e(['річ'], null, []), C), { decision: 'insufficient', reason: 'no_evidence' });
  assert.deepEqual(gateCandidate(e(['справа']), e(['річ'], null, []), B), { decision: 'classify' }, 'a proven basis of another dictionary lets it through');
  // kost / lys: different homograph numbers of one source
  assert.deepEqual(gateCandidate(e(['їжа'], 'x', [], 2), e(['мітла'], 'y', [], 1), C), { decision: 'other_binding', reason: 'homograph' });
  assert.deepEqual(gateCandidate(e(['курс']), e(['курс', 'курси']), C), { decision: 'classify' }, 'kurs without homograph numbers: not decided by the code');
  // service text and a phrase ending with a preposition
  assert.deepEqual(gateCandidate(e(['миша']), e(['протилежне до ^tung^']), C), { decision: 'insufficient', reason: 'broken_translation' });
  assert.equal(brokenTranslation('розумітися на'), true); assert.equal(brokenTranslation('мати змогу'), false); assert.equal(brokenTranslation('приймати вертикальне'), false);
  // the same words: one sense; a listed aspect pair: one sense; equal words alone never decide «independent»
  assert.deepEqual(gateCandidate(e(['ключ']), e(['ключ']), C), { decision: 'classify', display: 'same_words' }, 'C-1218-30: the same words go to the reviewer');
  assert.deepEqual(gateCandidate(e(['забути']), e(['забувати']), { ...C, aspectPairs: [{ variant: 'забувати', preferred_variant: 'забути' }] }), { decision: 'same', reason: 'aspect_pair' });
  assert.deepEqual(gateCandidate(e(['забути']), e(['забувати']), C), { decision: 'classify' }, 'an unlisted pair is the model\'s to judge');
  assert.deepEqual(gateCandidate(e(['сирий']), e(['вогкий', 'сирий']), C), { decision: 'classify' }, 'a shared word is no proof (rå)');
});
test('votes: a failure is no vote; a claim about the basis is checked, not outvoted; disagreement is marked', () => {
  assert.deepEqual(votesDecision(['independent', 'independent', 'independent']), { decision: 'independent', unstable: false, incomplete: false, missing: 0, votes: ['independent', 'independent', 'independent'] });
  assert.equal(votesDecision(['same', 'independent', 'independent']).decision, 'independent'); assert.equal(votesDecision(['same', 'independent', 'independent']).unstable, true);
  assert.equal(votesDecision(['same', 'same', 'independent']).decision, 'same');
  assert.equal(votesDecision(['insufficient', 'independent', 'independent']).decision, 'check_basis', 'sak: one vote «insufficient» stops the majority');
  assert.equal(votesDecision(['other_binding', 'independent', 'other_binding']).decision, 'check_basis', 'styr');
  assert.equal(votesDecision(['independent', 'failed', 'same']).decision, 'uncertain');
  assert.equal(votesDecision(['independent', 'failed', 'independent']).decision, 'independent'); assert.equal(votesDecision(['failed', 'failed']).decision, 'failed');
});
test('reuse: the same data and rules are never paid again; any change asks again', () => {
  const c = C.context, a = e(['вчити']), b = e(['вчитися']), k = decisionKeys(c, a, b);
  assert.deepEqual(decisionKeys(c, e(['вчити']), e(['вчитися'])), k);
  assert.notEqual(decisionKeys(c, a, { ...b, translations_uk: ['вчитися', 'навчатися'] }).directed, k.directed);
  assert.deepEqual(decisionKeys(c, a, { ...b, translations_uk: ['  вчитися '] }), k, 'spaces are not a change (case is, C-1218-26)');
  assert.notEqual(decisionKeys({ ...c, rules: 'C-1299-01' }, a, b).pair, k.pair, 'new rules');
  assert.equal(reusable({ ...k, decision: 'independent' }, k), true); assert.equal(reusable({ ...k, decision: 'failed' }, k), false, 'a failure is asked again');
  assert.equal(reusable({ ...k, decision: 'same' }, decisionKeys(c, a, e(['вчитися'], 'інше'))), false);
});
