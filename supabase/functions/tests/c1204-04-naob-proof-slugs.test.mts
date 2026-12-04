// C-1204-04: node --experimental-transform-types --test supabase/functions/tests/c1204-04-naob-proof-slugs.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { orderNaobProofSlugs, MAX_NAOB_PROOF_SLUGS } from '../lexical-worker/naob-expression-proof.ts';

test('more than 4 candidates no longer fail: bound slugs first, then the head word article', () => {
  const r = orderNaobProofSlugs(['igjennom', 'gjennom', 'gå_2', 'gå_1', 'passere', 'lese'], ['gå_1'], 'gå igjennom');
  assert.deepEqual(r.slugs, ['gå_1', 'gå_2', 'igjennom', 'gjennom']);
  assert.deepEqual(r.skipped, ['passere', 'lese']);
  assert.equal(r.slugs.length, MAX_NAOB_PROOF_SLUGS);
});
test('without a bound slug the head word article goes first; leading å is ignored', () => {
  const r = orderNaobProofSlugs(['seg', 'for', 'ta_1', 'noe', 'ta_2'], [], 'å ta noe for seg');
  assert.deepEqual(r.slugs, ['ta_1', 'ta_2', 'seg', 'for']);
  assert.deepEqual(r.skipped, ['noe']);
});
test('4 or fewer candidates are all read, order kept within a rank, duplicates dropped', () => {
  const r = orderNaobProofSlugs(['b', 'a', 'b'], [], 'x y');
  assert.deepEqual(r.slugs, ['b', 'a']);
  assert.deepEqual(r.skipped, []);
});
