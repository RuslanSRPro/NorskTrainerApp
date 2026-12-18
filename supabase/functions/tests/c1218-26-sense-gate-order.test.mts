// C-1218-26: the gaps the second independent check reproduced on C-1218-25 (18.12.2026): an early decision (same words, homograph
// numbers) skipped the checks of belonging; an unknown source counted as one source; a missing part of speech of the card skipped
// the gender; the retry budget started again with every run; the key and the prompt lost case and order.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { gateCandidate, collectVotes, decisionKeys, reviewInput, type SenseEntry, type ReviewContext } from '../_shared/sense-candidates.ts';

const kurs: ReviewContext = { rules: 'C-1218-03', lemma: 'kurs', card_pos: 'noun' };
const n = (gender: string | null, uk: string[], o: Partial<SenseEntry> = {}): SenseEntry =>
  ({ source: 'lexin', entry_id: 'lx:1', homograph: null, pos: 'noun', gender, translations_uk: uk, translations_en: ['course'], explanation_uk: 'напрям', examples: ['eksempel'], ...o });
const gate = (a: SenseEntry, b: SenseEntry, c: ReviewContext = kurs, pairs: any[] = []) => gateCandidate(a, b, { context: c, aspectPairs: pairs });

test('belonging is checked before the same words or an aspect pair can join two entries', () => {
  assert.deepEqual(gate(n('m', ['курс']), n('n', ['курс'], { explanation_uk: 'навчання' })), { decision: 'check_basis', reason: 'gender_differs' },
    'kurs en / et with the same Ukrainian word: it gave same / same_words');
  assert.deepEqual(gate(n(null, ['курс']), n('n', ['курс'])), { decision: 'wait', reason: 'morphology_missing' }, 'the same words, no gender');
  assert.deepEqual(gate(n('m', ['курс'], { pos: null }), n('m', ['курс'])), { decision: 'wait', reason: 'morphology_missing' });
  const v = (pos: string, uk: string[]) => n(null, uk, { pos, translations_en: ['get'] });
  assert.deepEqual(gate(v('verb', ['отримувати']), v('noun', ['отримати']), { ...kurs, card_pos: 'verb' }, [{ variant: 'отримати', preferred_variant: 'отримувати' }]),
    { decision: 'other_binding', reason: 'pos' }, 'a listed aspect pair does not join an entry of another part of speech');
  assert.deepEqual(gate(n('m', ['курс']), n('m', ['курс'])), { decision: 'classify', display: 'same_words' }, 'belonging proven; the same words go to the reviewer (C-1218-30)');
});

test('homograph numbers are compared only within one known source', () => {
  assert.deepEqual(gate(n('m', ['a'], { source: null, homograph: 1 }), n('m', ['b'], { source: null, homograph: 2 })), { decision: 'wait', reason: 'source_missing' },
    'two unknown sources: it gave other_binding');
  assert.deepEqual(gate(n('m', ['a'], { source: 'lexin', homograph: 1 }), n('m', ['b'], { source: '', homograph: 2 })), { decision: 'wait', reason: 'source_missing' });
  assert.deepEqual(gate(n('m', ['a'], { source: 'ordbokene', homograph: 1 }), n('m', ['b'], { source: 'lexin', homograph: 2 })), { decision: 'classify' },
    'numbers of two dictionaries are not one numbering');
  assert.deepEqual(gate(n('m', ['a'], { homograph: 1 }), n('m', ['b'], { homograph: 2 })), { decision: 'other_binding', reason: 'homograph' });
});

test('the part of speech of the card and of both entries are required and must agree', () => {
  assert.deepEqual(gate(n('m', ['a']), n('n', ['b']), { ...kurs, card_pos: null }), { decision: 'wait', reason: 'morphology_missing' }, 'no card_pos: it gave classify');
  assert.deepEqual(gate(n('m', ['a'], { pos: 'verb' }), n('m', ['b'])), { decision: 'check_basis', reason: 'current_pos_differs' });
  assert.deepEqual(gate(n('m', ['a']), n('m', ['b'], { pos: 'verb' })), { decision: 'other_binding', reason: 'pos' });
});

test('the retry budget belongs to the key, across restarts of the worker', async () => {
  let calls = 0; const fail = async (): Promise<'failed'> => { calls++; throw new Error('timeout'); };
  // the case of the check: answers independent / failed / failed stored after the first round, then the failures go on
  const first = await collectVotes({ key: 'k', votes: ['independent', 'failed', 'failed'], rounds: 1, failures: ['timeout', 'timeout'] }, 'k', fail);
  assert.equal(calls, 2, 'one retry round of the two missing'); assert.equal(first.exhausted, true); assert.equal(first.decision.decision, 'too_few');
  assert.deepEqual(first.state.failures.slice(-2), ['timeout', 'timeout'], 'the reason of a failure is kept');
  calls = 0; const restart = await collectVotes(first.state, 'k', fail);
  assert.equal(calls, 0, 'a new run of the worker pays nothing more: it gave 4 calls and started again'); assert.equal(restart.exhausted, true);
  calls = 0; let ok = 0; const judge = async () => { ok++; return 'same' as const; };
  const changed = await collectVotes(first.state, 'k2', judge);
  assert.equal(ok, 3, 'new data, new key: the old answer is not mixed with new ones'); assert.equal(changed.state.votes.filter((v) => v === 'independent').length, 0);
  assert.equal(changed.decision.decision, 'same');
});

test('the prompt gets the dictionary text as it is; the key ignores only spaces', () => {
  const a = n('m', ['Курс', 'напрям'], { examples: ['Skipet holdt kursen.', 'Han tok et kurs.'] }), b = n('n', ['курс'], { explanation_uk: '  навчання ' });
  const r = reviewInput(kurs, a, b);
  assert.deepEqual(r.current.uk, ['Курс', 'напрям'], 'case and order kept'); assert.deepEqual(r.current.examples, ['Skipet holdt kursen.', 'Han tok et kurs.']);
  assert.equal(r.candidate.explanation, '  навчання ', 'the original text, not a normalised one');
  const k = decisionKeys(kurs, a, b).directed;
  assert.equal(decisionKeys(kurs, a, { ...b, explanation_uk: 'навчання' }).directed, k, 'spaces only: the same key');
  assert.notEqual(decisionKeys(kurs, { ...a, translations_uk: ['курс', 'напрям'] }, b).directed, k, 'case: another key');
  assert.notEqual(decisionKeys(kurs, { ...a, translations_uk: ['напрям', 'Курс'] }, b).directed, k, 'order: another key');
  assert.equal(decisionKeys(kurs, a, b).pair, decisionKeys(kurs, b, a).pair, 'the pair is still symmetric');
});
