import test from 'node:test';
import assert from 'node:assert/strict';
import { parseWiktionarySenses } from '../_shared/source-senses.ts';
test('English domain: only Bokmål, own POS definition and example', () => {
  const html = '<h2>Danish</h2><h3 id="Adverb">Adverb</h3><ol><li>wrong</li></ol>' +
    '<h2><span>Norwegian Bokmål</span></h2><h3 id="Adverb_2">Adverb</h3><ol><li>at a high price<dl><dd>Det kostet dyrt.</dd></dl></li></ol>' +
    '<h2>Norwegian Nynorsk</h2><h3 id="Adverb_3">Adverb</h3><ol><li>other</li></ol>';
  const senses = parseWiktionarySenses(html, 'dyrt', false);
  assert.equal(senses.length, 1);
  assert.equal(senses[0].pos, 'adverb');
  assert.equal(senses[0].definition, 'at a high price');
  assert.deepEqual(senses[0].examples, ['Det kostet dyrt.']);
});
test('Norwegian domain retains separate homonym sections', () => {
  const html = '<h2 id="Norsk">Norsk</h2><h3 id="Substantiv">Substantiv</h3><ol><li>book</li></ol>' +
    '<h3 id="Substantiv_2">Substantiv 2</h3><ol><li>beech</li></ol>';
  const senses = parseWiktionarySenses(html, 'bok');
  assert.equal(senses.length, 2);
  assert.notEqual(senses[0].entry_id, senses[1].entry_id);
});
test('English domain does not infer Bokmål from another language', () => {
  assert.deepEqual(parseWiktionarySenses('<h2>Swedish</h2><h3 id="Verb">Verb</h3><ol><li>shine</li></ol>', 'lyse', false), []);
});
