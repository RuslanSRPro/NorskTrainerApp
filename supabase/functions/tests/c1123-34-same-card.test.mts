// C-1123-34: one AI pass per card per analysis - the split of a page into primary items and twins
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { SAME_CARD_OTHER_ITEM, splitSameCardItems } from '../_shared/d10-same-card-items.ts';

test('the twin of a card is not sent; its primary is', () => {
  const items = [{ id: 'a1', lexeme_id: 'bry' }, { id: 'a2', lexeme_id: 'bry' }, { id: 'a5', lexeme_id: 'hus' }];
  const map = new Map([['a1', 'a1'], ['a2', 'a1'], ['a5', 'a5']]);
  const { primary, twins } = splitSameCardItems(items, map);
  assert.deepEqual(primary.map((i) => i.id), ['a1', 'a5']);
  assert.deepEqual(twins.map((i) => i.id), ['a2']);
});

test('a twin whose primary is on another page is still a twin', () => {
  const { primary, twins } = splitSameCardItems([{ id: 'a2' }], new Map([['a2', 'a1']]));
  assert.deepEqual(primary, []);
  assert.deepEqual(twins.map((i) => i.id), ['a2']);
});

test('fail open: an item without an answer stays primary', () => {
  const { primary, twins } = splitSameCardItems([{ id: 'x1' }, { id: 'x2' }], new Map());
  assert.deepEqual(primary.map((i) => i.id), ['x1', 'x2']);
  assert.deepEqual(twins, []);
});

test('outcome code', () => assert.equal(SAME_CARD_OTHER_ITEM, 'same_card_other_item'));
