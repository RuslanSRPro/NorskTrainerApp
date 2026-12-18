// C-1218-25: the gaps the independent check of C-1218-24 reproduced (18.12.2026) - votes with failures, a reuse key that is
// symmetric where the verdict is and complete for everything the reviewer sees, homonyms without morphology, an aspect pair
// inside a mixed entry, the top-up of missing votes without paying the whole set again.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { gateCandidate, votesDecision, decisionKeys, reusable, collectVotes, reviewInput, type SenseEntry, type ReviewContext } from '../_shared/sense-candidates.ts';

const ctx: ReviewContext = { rules: 'C-1218-03', lemma: 'låne', card_pos: 'verb' };
const lx = (id: string, uk: string[], en: string[], o: Partial<SenseEntry> = {}): SenseEntry => // C-1218-26: source and part of speech are required
  ({ source: 'lexin', entry_id: id, homograph: null, pos: 'verb', gender: null, translations_uk: uk, translations_en: en, explanation_uk: 'толкування', examples: ['eksempel'], ...o });
const A = lx('lx:1', ['позичати'], ['borrow']);
const B = lx('lx:2', ['позичати'], ['lend'], { explanation_uk: 'давати', examples: ['låne ut'] });

test('1-2 votes: one answer of three is not enough; two agreeing answers decide; semantic and technical doubt are separate', () => {
  const d = (v: any[]) => { const r = votesDecision(v); return [r.decision, r.unstable, r.incomplete]; };
  assert.deepEqual(d(['independent', 'independent', 'independent']), ['independent', false, false]);
  assert.deepEqual(d(['independent', 'independent', 'same']), ['independent', true, false]);
  assert.deepEqual(d(['independent', 'independent', 'failed']), ['independent', false, true], 'confirmed, the run technically incomplete');
  assert.deepEqual(d(['independent', 'failed', 'failed']), ['too_few', false, true], 'reproduced on C-1218-24: it gave independent, stable');
  assert.deepEqual(d(['same', 'failed', 'failed']), ['too_few', false, true]);
  assert.deepEqual(d(['independent', 'same', 'failed']), ['uncertain', true, true], 'no majority');
  assert.deepEqual(d(['failed', 'failed', 'failed']), ['failed', false, true]);
  assert.equal(votesDecision(['independent', 'independent', 'insufficient']).decision, 'check_basis');
  assert.equal(votesDecision(['insufficient', 'failed', 'failed']).decision, 'check_basis', 'a claim about the basis stops publication whatever the count');
  assert.equal(votesDecision(['independent', 'failed', 'failed']).missing, 2);
});

test('11 a retry after a partial failure keeps the answers and pays only for the missing ones', async () => {
  let calls = 0; const judge = async () => { calls++; return 'independent' as const; };
  const r = await collectVotes({ key: 'k', votes: ['independent', 'failed', 'failed'], rounds: 1, failures: [] }, 'k', judge);
  assert.equal(calls, 2, 'two calls, not three'); assert.equal(r.decision.decision, 'independent'); assert.equal(r.decision.incomplete, false);
  calls = 0; const full = await collectVotes({ key: 'k', votes: ['independent', 'same', 'independent'], rounds: 1, failures: [] }, 'k', judge);
  assert.equal(calls, 0, 'a complete set is not asked again'); assert.equal(full.decision.decision, 'independent');
  // a failing call is retried once only; what is still missing stays marked, nothing is published on one answer
  let n = 0; const flaky = async () => { n++; return n === 1 ? 'same' as const : 'failed' as const; };
  const p = await collectVotes(null, 'k', flaky);
  assert.equal(n, 5, 'three calls and one retry round of the two missing'); assert.equal(p.decision.decision, 'too_few');
});

test('3-4 reuse: a symmetric verdict holds after the entries change places; a claim about one entry keeps its direction', () => {
  const ab = decisionKeys(ctx, A, B), ba = decisionKeys(ctx, B, A);
  for (const decision of ['independent', 'same', 'uncertain']) assert.equal(reusable({ ...ab, decision }, ba), true, decision + ' after the swap: no new payment');
  assert.equal(reusable({ ...ab, decision: 'check_basis' }, ba), false, 'a doubt about the candidate is not a doubt about the other entry');
  assert.equal(reusable({ ...ab, decision: 'check_basis' }, ab), true);
  assert.equal(reusable({ ...ab, decision: 'too_few' }, ab), false); assert.equal(reusable({ ...ab, decision: 'failed' }, ab), false);
});

test('5-7 the key holds everything the reviewer sees: a change of any of it asks again', () => {
  const k = decisionKeys(ctx, A, B).directed;
  assert.notEqual(decisionKeys(ctx, A, { ...B, translations_en: ['borrow'] }).directed, k, 'låne: only the English changed (reproduced on C-1218-24)');
  assert.notEqual(decisionKeys({ ...ctx, otherBasis: { key: 'ob:bm:9:1', text: 'gi lån' } }, A, B).directed, k, 'a basis restored after check_basis');
  assert.notEqual(decisionKeys(ctx, A, { ...B, gender: 'n' }).directed, k, 'gender stored by point 7');
  // the key is exactly the review input the prompt is built from, and that input carries every field the reviewer needs
  const base = reviewInput({ ...ctx, otherBasis: { key: 'ob:bm:9:1', text: 'gi lån' } }, A, B);
  assert.equal(decisionKeys({ ...ctx, otherBasis: { key: 'ob:bm:9:1', text: 'gi lån' } }, A, B).directed, JSON.stringify(base), 'the key is the review input (it has no extra spaces here)');
  assert.deepEqual(Object.keys(base).sort(), ['basis', 'candidate', 'card_pos', 'current', 'lemma', 'rules']);
  assert.deepEqual(Object.keys(base.candidate).sort(), ['en', 'entry_id', 'examples', 'explanation', 'gender', 'gender_basis', 'homograph', 'pos', 'source', 'uk']);
  for (const [field, v] of Object.entries({ source: 'ordbokene', entry_id: 'lx:9', homograph: 2, pos: 'noun', explanation_uk: 'інше', examples: ['annet'] }))
    assert.notEqual(decisionKeys(ctx, A, { ...B, [field]: v }).directed, k, field);
  assert.notEqual(decisionKeys({ ...ctx, lemma: 'låne ut' }, A, B).directed, k, 'lemma'); assert.notEqual(decisionKeys({ ...ctx, card_pos: 'noun' }, A, B).directed, k, 'card_pos');
  assert.equal(decisionKeys(ctx, A, { ...B, translations_uk: ['  позичати '] }).directed, k, 'spaces are not a change');
  assert.notEqual(decisionKeys(ctx, A, { ...B, translations_uk: ['Позичати'] }).directed, k, 'case is (C-1218-26)');
});

test('8 kurs: homonyms without numbers are not judged without morphology; different genders are no proof either way', () => {
  const n = (id: string, uk: string[], g: string | null) => lx(id, uk, ['course'], { pos: 'noun', gender: g });
  const c = { ...ctx, lemma: 'kurs', card_pos: 'noun' };
  assert.deepEqual(gateCandidate(n('lx:1', ['курс'], null), n('lx:2', ['курси'], null), { context: c }), { decision: 'wait', reason: 'morphology_missing' },
    'C-1218-23: classify, then independent 3 of 3');
  assert.deepEqual(gateCandidate(n('lx:1', ['курс'], 'm'), n('lx:2', ['курси'], 'n'), { context: c }), { decision: 'check_basis', reason: 'gender_differs' });
  assert.deepEqual(gateCandidate(n('lx:1', ['курс'], 'm/f'), n('lx:2', ['курси'], 'f'), { context: c }), { decision: 'classify' }, 'a gender variant of one lexeme is no homonym');
  assert.deepEqual(gateCandidate(lx('lx:1', ['позичати'], ['borrow']), lx('lx:2', ['позика'], ['loan'], { pos: 'noun' }), { context: ctx }), { decision: 'other_binding', reason: 'pos' });
  assert.deepEqual(gateCandidate(lx('lx:1', ['позичати'], ['borrow']), lx('lx:2', ['позика'], ['loan'], { pos: null }), { context: ctx }), { decision: 'wait', reason: 'morphology_missing' });
});

test('9 an aspect pair inside a mixed entry proves no extra position, not the identity of the two entries', () => {
  const pairs = [{ variant: 'отримати', preferred_variant: 'отримувати' }];
  const mixed = lx('lx:1', ['отримувати', 'дозволятися'], ['get']), one = lx('lx:2', ['отримати'], ['get']);
  assert.deepEqual(gateCandidate(mixed, one, { context: ctx, aspectPairs: pairs }), { decision: 'covered', reason: 'aspect_pair' });
  assert.deepEqual(gateCandidate(lx('lx:1', ['отримувати'], ['get']), one, { context: ctx, aspectPairs: pairs }), { decision: 'same', reason: 'aspect_pair' }, 'both sides covered: one sense');
  assert.deepEqual(gateCandidate(one, mixed, { context: ctx, aspectPairs: pairs }), { decision: 'classify' }, 'the other way «дозволятися» has no partner');
});

test('stå and sak: no explanation and no example is decided before the cut translation is even looked at', () => {
  assert.deepEqual(gateCandidate(lx('lx:1', ['стояти'], ['stand']), lx('lx:2', ['приймати вертикальне'], ['stand up'], { explanation_uk: null, examples: [] }), { context: ctx }),
    { decision: 'insufficient', reason: 'no_evidence' });
});
