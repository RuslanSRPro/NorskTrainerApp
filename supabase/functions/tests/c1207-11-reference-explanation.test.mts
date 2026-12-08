// C-1207-11 (decided 08.12.2026): «jamfør svak bøyning» of the article sterk bøyning (Ordbokene 105467) is a reference
// (label «jf» + article ref, content "$ $"), not a second meaning; it made the card multi_sense (high review). The nodes are
// the real ones of query 1059. A text filter on «jamfør» is NOT used: an explanation with its own text keeps its meaning.
// Run: node --experimental-transform-types --test supabase/functions/tests/c1207-11-reference-explanation.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isReferenceOnlyExplanation, ownExplanationTexts } from '../ai-enrichment-worker/ordbokene-expression-context.ts';

const meaning = { items: [], type_: 'explanation', attest: [],
  content: 'om verb i germanske språk: bøyning uten tillagt endelse i preteritum, ofte med vokalendring i rotstavelsen' };
const jamfor = { items: [{ id: 'jf', type_: 'entity' }, { type_: 'article_ref', lemmas: [{ id: 2875376, hgno: 0, lemma: 'svak bøyning', type_: 'lemma' }], article_id: 130994 }],
  type_: 'explanation', attest: [], content: '$ $' };
const seRef = { items: [{ type_: 'article_ref', lemmas: [{ lemma: 'sterk' }], article_id: 57064 }], type_: 'explanation', content: 'Se: $' };

test('the real nodes of article 105467: one meaning, the jamfør reference is not a meaning', () => {
  assert.equal(isReferenceOnlyExplanation(meaning), false);
  assert.equal(isReferenceOnlyExplanation(jamfor), true);
  assert.deepEqual(ownExplanationTexts([{ type_: 'definition', elements: [meaning, jamfor, seRef] }]), [meaning.content]);
});

test('an explanation with its own text that mentions a reference stays a meaning', () => {
  const own = { items: [{ id: 'jf', type_: 'entity' }, { type_: 'article_ref', lemmas: [{ lemma: 'svak bøyning' }], article_id: 1 }],
    type_: 'explanation', content: 'bøyning uten endelse, $ $' };
  assert.equal(isReferenceOnlyExplanation(own), false);
  const textOnly = { items: [], type_: 'explanation', content: 'jamfør svak bøyning' };   // plain text: not judged by the word
  assert.equal(isReferenceOnlyExplanation(textOnly), false);
});

test('a label of another role beside article refs is not a reference-only explanation', () => {
  const other = { items: [{ id: 'bt', type_: 'entity' }, { type_: 'article_ref', lemmas: [{ lemma: 'x' }], article_id: 2 }], type_: 'explanation', content: '$ $' };
  assert.equal(isReferenceOnlyExplanation(other), false);
});

test('nested sub-articles are not entered (unchanged)', () => {
  const sub = { type_: 'sub_article', elements: [{ type_: 'explanation', items: [], content: 'annet uttrykk' }] };
  assert.deepEqual(ownExplanationTexts([sub, meaning]), [meaning.content]);
});
