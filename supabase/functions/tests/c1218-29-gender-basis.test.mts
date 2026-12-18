// C-1218-29: the check of C-1218-28 (18.12.2026): the basis of the gender is stored, and masculine against feminine is no conflict
// (variants of one Bokmål noun; a definite form proves one attested gender). Only neuter against m / f stops a candidate.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { gateCandidate, type SenseEntry, type ReviewContext } from '../_shared/sense-candidates.ts';

const c: ReviewContext = { rules: 'C-1218-03', lemma: 'bok', card_pos: 'noun' };
const n = (gender: string, uk: string[]): SenseEntry =>
  ({ source: 'lexin', entry_id: 'lx:1', homograph: null, pos: 'noun', gender, translations_uk: uk, translations_en: ['book'], explanation_uk: 'x', examples: ['e'] });
const gate = (a: string, b: string) => gateCandidate(n(a, ['книга']), n(b, ['книжка']), { context: c }).decision;

test('gender: neuter against common gender is a conflict; masculine against feminine is not', () => {
  assert.equal(gate('m', 'f'), 'classify', '«boken» / «boka»: it gave check_basis');
  assert.equal(gate('m', 'm/f'), 'classify');
  assert.equal(gate('m', 'n'), 'check_basis', 'kurs: kursen / kurset');
  assert.equal(gate('m/f', 'n'), 'check_basis');
  assert.equal(gate('m/n', 'f'), 'classify', 'a set with a common gender is compatible with m / f');
  assert.equal(gate('n', 'n'), 'classify');
});
