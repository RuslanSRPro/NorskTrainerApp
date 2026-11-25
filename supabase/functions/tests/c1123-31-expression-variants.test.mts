// C-1123-31: one dictionary entry with several spellings - the shared reading of the notation
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  expandExpressionVariants, formatVariantLemma, hasSpellingVariants, variantSegments, variantWordRanges,
} from '../_shared/expression-variants.ts';
import { expandVariants } from '../frequency-level-worker/terms.ts';

test('brackets: every alternative is a spelling', () => {
  assert.deepEqual(expandExpressionVariants('[være|bli] skilt'), ['være skilt', 'bli skilt']);
  assert.deepEqual(expandExpressionVariants('å [få|ha] fram'), ['få fram', 'ha fram']);
  assert.equal(expandExpressionVariants('[fare|sette|stryke] på [dør|døren]').length, 6);
});

test('optional part: long and short (both), only short at an edge for the frequency counter', () => {
  assert.deepEqual(expandExpressionVariants('gå (under) seil'), ['gå under seil', 'gå seil']);
  assert.deepEqual(expandExpressionVariants('x (for)'), ['x for', 'x']);
  assert.deepEqual(expandExpressionVariants('x (for)', { edgeOptional: 'short' }), ['x']);
});

test('slash only when asked, and in the title only inside several words', () => {
  assert.deepEqual(expandExpressionVariants('kikke/se på'), ['kikke/se på']);
  assert.deepEqual(expandExpressionVariants('kikke/se på', { slash: true }), ['kikke på', 'se på']);
  assert.equal(hasSpellingVariants('hen/hun'), false);
  assert.equal(formatVariantLemma('hen/hun'), 'hen/hun');
  assert.equal(formatVariantLemma('kikke/se på'), 'kikke / se på');
});

test('title: brackets become " / ", text without alternatives is unchanged', () => {
  assert.equal(formatVariantLemma('[være|bli] skilt'), 'være / bli skilt');
  assert.equal(formatVariantLemma('gå (under) seil'), 'gå (under) seil');
  assert.equal(formatVariantLemma('glede seg til'), 'glede seg til');
  assert.deepEqual(variantSegments('[være|bli] skilt'), [
    { text: 'være / bli', variant: true }, { text: ' skilt', variant: false }]);
});

test('example: only the differing words of the spelling used are marked', () => {
  const text = 'De ble skilt i fjor.';
  assert.deepEqual(variantWordRanges(text, { start: 3, end: 12 }, '[være|bli] skilt'), [{ start: 3, end: 6 }]);
  assert.deepEqual(variantWordRanges(text, { start: 3, end: 12 }, 'bli skilt'), []);
});

test('the frequency counter reads the notation as before', () => {
  assert.deepEqual(expandVariants('ta (seg) [inn|ut] (igjen)'),
    ['ta seg inn', 'ta seg ut', 'ta inn', 'ta ut']);
  assert.deepEqual(expandVariants('kikke/se på'), ['kikke/se på']);
});
