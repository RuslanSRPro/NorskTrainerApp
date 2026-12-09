// C-1207-18: the check right before a kept review verdict is published (review-continuation-flow confirmBeforePublish):
// the row must still be ours (live claim) and of the reviewed basis, and the CURRENT basis (rebuilt from the database by
// the caller) must equal the reviewed one. A late handler or a changed basis publishes nothing.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-18-publish-confirm.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { confirmBeforePublish, publishBlockedError } from '../ai-enrichment-worker/review-continuation-flow.ts';
import { reviewDeferral } from '../ai-enrichment-worker/review-risk.ts';

function fakeStore(owner: string, sha: string) {
  const log: string[] = [];
  const row = { status: 'reviewed', token: owner as string | null, context_sha: sha };
  return { log, row, store: {
    confirm: async (_id: string, token: string, contextSha: string) => { log.push('confirm');
      return row.status === 'reviewed' && row.token === token && row.context_sha === contextSha; },
    close: async (_id: string, token: string, status: string) => { log.push(`close:${status}`);
      if (row.token === token || row.token === null) { row.status = status; row.token = null; return true; } return false; },
    release: async (_id: string, token: string) => { log.push('release'); if (row.token === token) row.token = null; return 0; },
  } as any };
}
const kept = (sha: string) => ({ row: { id: 'r1' }, ident: { contextSha: sha } } as any);
const card = { kind: 'expression', id: 'e1', lemma: 'fare feil' };

test('owner, same basis now: publish (null), the basis is re-read once', async () => {
  const f = fakeStore('t1', 'A'); let reads = 0;
  assert.equal(await confirmBeforePublish(f.store, 't1', kept('A'), async () => { reads++; return true; }), null);
  assert.equal(reads, 1);
  assert.equal(f.row.status, 'reviewed');
});

test('a late handler (token replaced by a newer run): nothing published, the basis is not even read, the row untouched', async () => {
  const f = fakeStore('t2', 'A'); let reads = 0;
  const r = await confirmBeforePublish(f.store, 't1', kept('A'), async () => { reads++; return true; });
  assert.equal(r, 'not_owner');
  assert.equal(reads, 0);
  assert.deepEqual(f.log, ['confirm']);
  assert.equal(f.row.token, 't2');
  assert.equal(reviewDeferral(String(publishBlockedError(card, r!).error)), 'claimed');
});

test('the basis changed during the review: the old verdict is closed as superseded, never published', async () => {
  const f = fakeStore('t1', 'A');
  const r = await confirmBeforePublish(f.store, 't1', kept('A'), async () => false);
  assert.equal(r, 'basis_changed');
  assert.equal(f.row.status, 'superseded');
  assert.match(String(publishBlockedError(card, r!).error), /basis changed during the review/);
});

test('the current basis cannot be read: nothing published, the row released (retried), not superseded', async () => {
  const f = fakeStore('t1', 'A');
  const r = await confirmBeforePublish(f.store, 't1', kept('A'), async () => { throw new Error('read failed'); });
  assert.equal(r, 'basis_unknown');
  assert.equal(f.row.status, 'reviewed');
  assert.equal(f.row.token, null);
});

test('a row of another basis (context_sha differs): refused by the database check', async () => {
  const f = fakeStore('t1', 'OLD');
  assert.equal(await confirmBeforePublish(f.store, 't1', kept('NEW'), async () => true), 'not_owner');
});
