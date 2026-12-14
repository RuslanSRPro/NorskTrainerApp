import { test } from 'node:test';
import assert from 'node:assert/strict';
import { continuationWaitOf } from '../_shared/d10-enrichment-residue-policy.ts';

test('unconfirmed verdict ownership spends the SQL wait budget', () => {
  assert.deepEqual(continuationWaitOf([
    'AI_REVIEW_DEFERRED: claimed - no confirmed claim for this verdict',
  ]), { kind: 'claimed', counts: true, retryAfter: 60 });
});

test('a live owner keeps its retry delay and shares the wait limit', () => {
  assert.deepEqual(continuationWaitOf([
    'AI_REVIEW_DEFERRED: claimed - retry_after_s=120',
  ]), { kind: 'claimed', counts: true, retryAfter: 125 });
});

test('review timeouts still use their separate counter', () => {
  assert.equal(continuationWaitOf(['AI_REVIEW_DEFERRED: timeout'])?.counts, false);
});
