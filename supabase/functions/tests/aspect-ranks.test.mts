// C-1117-22: chain 8 (translation-aspect-reorder-worker) ranks a group without ties.
//   node --experimental-strip-types --test supabase/functions/tests/aspect-ranks.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { groupRanks, hasRankTies } from '../translation-aspect-reorder-worker/ranks.ts';

// trekke, entry 6248 as found by query 606: "тягати" kept rank 1 next to the AI's "тягти" = 1
const trekke = [
  { id: 'a', translation: 'тягати', translation_rank: 1 },
  { id: 'b', translation: 'тягти', translation_rank: 1 },
  { id: 'c', translation: 'волокти', translation_rank: 2 },
  { id: 'd', translation: 'волочити', translation_rank: 3 }];

test('a variant the AI did not return goes after its list, no two equal ranks', () => {
  const r = groupRanks(trekke, ['тягти', 'волокти', 'волочити']);
  assert.deepEqual([...r.entries()].sort(), [['a', 4], ['b', 1], ['c', 2], ['d', 3]]);
  assert.equal(new Set(r.values()).size, trekke.length);
});

test('the whole group ordered by the AI', () => {
  const r = groupRanks(trekke, ['тягти', 'тягати', 'волокти', 'волочити']);
  assert.deepEqual([r.get('b'), r.get('a'), r.get('c'), r.get('d')], [1, 2, 3, 4]);
});

test('ties are found; without an AI order the old order is kept and ties are split by id', () => {
  assert.equal(hasRankTies(trekke), true);
  assert.equal(hasRankTies(trekke.slice(1)), false);
  const r = groupRanks(trekke, []);
  assert.deepEqual([r.get('a'), r.get('b'), r.get('c'), r.get('d')], [1, 2, 3, 4]);
});
