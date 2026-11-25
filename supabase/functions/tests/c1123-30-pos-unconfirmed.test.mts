// C-1123-30: grey card with an unconfirmed part of speech is not sent to the AI translation.
//   node --experimental-strip-types --test supabase/functions/tests/c1123-30-pos-unconfirmed.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { isPosUnconfirmedItem, POS_UNCONFIRMED_SKIPPED } from '../_shared/d10-pos-unconfirmed.ts';
test('pos not confirmed (both markers) -> skipped', () => {
  assert.equal(isPosUnconfirmedItem({ card_pos_not_confirmed: true }), true);
  assert.equal(isPosUnconfirmedItem({ card_pos_not_confirmed: 'true' }), true);
  assert.equal(isPosUnconfirmedItem({ card_action: 'pos_not_confirmed', gray_reason: 'CONFIRMED_ARTICLE_POS_CONFLICT' }), true);
});
test('confirmed, linked, empty or missing summary -> sent to AI as before', () => {
  for (const s of [{ card_pos_not_confirmed: false, card_action: 'linked' }, {}, null, undefined, { card_action: 'promoted' }]) {
    assert.equal(isPosUnconfirmedItem(s), false);
  }
});
test('outcome code', () => assert.equal(POS_UNCONFIRMED_SKIPPED, 'pos_unconfirmed_skipped'));
