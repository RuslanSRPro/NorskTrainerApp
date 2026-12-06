// C-1203-02 (A): NAOB writes optional letters inside a word as like(så). sameNaobExpression expands them on both sides;
// the rule "the source must cover every variant of the card" and the separate optional word «gode (med)» are unchanged.
// node --experimental-transform-types --test supabase/functions/tests/c1203-02-same-naob-expression.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { sameNaobExpression as same } from '../ai-enrichment-worker/expression-quality.ts';

test('like(så) in the source covers the card variants [like|likeså] (the proverb of job 2115234f)', () => {
  assert.equal(same('det er like(så) godt å hoppe i det (som å krype i det)',
                    'det er [like|likeså] godt å hoppe i det (som å krype i det)'), true);
});
test('the coverage rule stays: one variant in the source does not cover two card variants', () => {
  assert.equal(same('gi seg god tid', '[gi|ta] seg god tid'), false);
  assert.equal(same('det er like godt å hoppe i det', 'det er [like|likeså] godt å hoppe i det'), false);
  assert.equal(same('gi/ta seg god tid', '[gi|ta] seg god tid'), true);
});
// C-1206-05 (D70 revised 06.12.2026): a separate optional word is expanded too (as the database identity does); the
// coverage stays directed - the source must cover every spelling of the card
test('a separate optional word in parentheses: expanded, directed coverage', () => {
  assert.equal(same('holde til gode (med)', 'holde til gode (med)'), true);
  assert.equal(same('holde til gode', 'holde til gode (med)'), false);
  assert.equal(same('holde til gode (med)', 'holde til gode'), true);
});
test('the leading å, case and brackets behave as before; the card with its own like(så) matches the same source', () => {
  assert.equal(same('å holde til gode (med)', 'holde til gode (med)'), true);
  assert.equal(same('Det er like(så) godt', 'det er like(så) godt'), true);
  assert.equal(same('det er like godt', 'det er like(så) godt'), false);
});
test('different text is still different', () => {
  assert.equal(same('det er like(så) godt å hoppe i det', 'det er [like|likeså] godt å krype i det'), false);
  assert.equal(same('', 'x'), false);
});

// C-1204-03: optional letters at the start of a word (queries 957/958)
test('(i)mellom, (i)gjennom and (strids)luren in the source cover the card variants', () => {
  assert.equal(same('gå (i)mellom', 'gå [imellom|mellom]'), true);
  assert.equal(same('stryke (i)gjennom', 'stryke [igjennom|gjennom]'), true);
  assert.equal(same('blåse i (strids)luren', 'blåse i [stridsluren|luren]'), true);
  assert.equal(same('gå noen til hjerte(t)', 'gå noen til [hjerte|hjertet]'), true);
  assert.equal(same('se noe på noe(n)', 'se noe på [noe|noen]'), true);
});
test('C-1204-03 keeps the coverage rule and the separate optional word', () => {
  assert.equal(same('gå mellom', 'gå [imellom|mellom]'), false);
  assert.equal(same('gå (i)mellom', 'gå [imellom|mellom|blant]'), false);
  assert.equal(same('holde til gode', 'holde til gode (med)'), false);
  assert.equal(same('holde til gode (med)', 'holde til gode (med)'), true);
});
