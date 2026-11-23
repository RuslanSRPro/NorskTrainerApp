import test from 'node:test';
import assert from 'node:assert/strict';
import { naobSnapshot } from '../_shared/naob-snapshot.ts';
test('snapshot binds the exact parsed HTML and original fetch time', async () => {
  const at = '2026-11-21T10:00:00Z';
  const a = await naobSnapshot('abc', at);
  assert.equal(a.source_fetched_at, at);
  assert.equal(a.source_html_sha256, 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  assert.notEqual(a.source_html_sha256, (await naobSnapshot('abcd', at)).source_html_sha256);
});
test('unknown source time must not become fresh extraction evidence', async () => {
  await assert.rejects(() => naobSnapshot('abc', null), /NAOB_SOURCE_FETCH_TIME_MISSING/);
});
