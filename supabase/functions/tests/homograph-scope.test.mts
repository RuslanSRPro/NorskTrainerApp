// C-1117-26 (R8/R9): two cards of one spelling and part of speech are two lexeme_id; a Lexin entry is a source of a
// card only when it is bound to that card (its own rows). Case bok: ec9da2b9 "book" owns entry 506, ff26110c "beech"
// owns none (the Lexin worker could not bind the beech entry by forms).
//   node --experimental-strip-types --test supabase/functions/tests/homograph-scope.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { boundNaobSource, naobBindingFromRpc, ownLexinEntries } from '../ai-enrichment-worker/homograph-scope.ts';
import { isResidueRetryable } from '../_shared/d10-enrichment-residue-policy.ts';
import { previousMainSenseSkip, basisSenses, sourceSenseError, noArticleContext } from '../ai-enrichment-worker/pos-sense-guard.ts';

const lexinSenses = [
  { entry_id: '506', sense_no: 'hom-1', definition: 'trykt skrift', translation_uk: 'книга' },
  { entry_id: '507', sense_no: 'hom-2', definition: 'et lauvtre', translation_uk: 'бук' }];
const cards = { book: { id: 'ec9da2b9', own: new Set(['506']) }, beech: { id: 'ff26110c', own: new Set<string>() } };

test('each lexeme_id sees only its own Lexin entries; the neighbour\'s entry never reaches its context', () => {
  assert.deepEqual(ownLexinEntries(lexinSenses, cards.book.own).map((e) => e.entry_id), ['506']);
  assert.deepEqual(ownLexinEntries(lexinSenses, cards.beech.own), []);          // "книга" is not a hint for "бук"
  assert.deepEqual(ownLexinEntries(lexinSenses, null).map((e) => e.entry_id), ['506', '507']);   // no homograph card
});

test('a Lexin context built from the book card\'s own entries: the beech entry is not offered', () => {
  const text = 'Lexin (substantiv): sense lexin:506 (hom-1): trykt skrift; Lexin uk translation: книга';
  const c = noArticleContext('bok', 'noun', { Lexin: text }, { basisSource: 'Lexin' });
  assert.deepEqual(basisSenses(JSON.parse(c)).senses.map((x) => x.ref), ['lexin:506']);
  const ask = (refs: string[]) => sourceSenseError({ ref: 0, lemma: 'bok', pos: 'noun', context: c,
    missing: ['translation_ua', 'translation_en'], answer: { translation_ua: ['x'], translation_en: ['y'], sense_refs: refs } });
  assert.equal(ask(['lexin:507']), 'AI_SENSE_REF_UNKNOWN');
  assert.equal(ask(['lexin:506']), null);
});

test('previous main sense with a restrictive label is not kept automatically', () => {
  const c = { senses: [
    { sense_id: '1:2', definition: 'a', labels: [{ code: 'gml' }], restrictive: true, undecided: false },
    { sense_id: '1:3', definition: 'b', labels: [], restrictive: false, undecided: false }] };
  const ev = { review: { status: 'accepted', approved_proposal: { answer: { sense_refs: ['1:2'] } } } };
  assert.equal(previousMainSenseSkip(c, '1:2', ev), 'previous_restrictive_label');
  assert.equal(previousMainSenseSkip(c, '1:3', { review: { status: 'accepted', approved_proposal: { answer: { sense_refs: ['1:3'] } } } }), null);
});

test('NAOB binding is the only article offered; a bound article without a definition stops fallback', () => {
  assert.equal(boundNaobSource({ slug: 'brenne_3', definition: 'ved til brensel' }, 'brenne', 'noun'),
    'NAOB brenne_3 (brenne, noun): ved til brensel');
  assert.equal(boundNaobSource(null, 'brenne', 'noun'), null);
  assert.throws(() => boundNaobSource({ slug: 'brenne_3', definition: '  ' }, 'brenne', 'noun'),
    /NAOB_BOUND_ARTICLE_WITHOUT_DEFINITION brenne_3/);
});

test('C-1119-11 (W25): a failed binding read throws a retryable error, never "no binding"', () => {
  assert.deepEqual(naobBindingFromRpc([{ slug: 'brenne_3', definition: 'ved' }], null), { slug: 'brenne_3', definition: 'ved' });
  assert.equal(naobBindingFromRpc([], null), null);
  assert.equal(naobBindingFromRpc(null, null), null);
  let message = '';
  try { naobBindingFromRpc(null, { message: 'canceling statement due to statement timeout' }); }
  catch (error) { message = (error as Error).message; }
  assert.match(message, /^NAOB_BINDING_READ_FAILED/);
  // the batch worker sees the item's error text: it must be retried, not failed or "no data"
  assert.equal(isResidueRetryable(200, [{ id: 'x', error: message }]), true);
});
