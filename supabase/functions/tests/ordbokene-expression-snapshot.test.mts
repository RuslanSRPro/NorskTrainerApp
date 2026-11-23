import test from 'node:test';
import assert from 'node:assert/strict';
import { ownExpressionSnapshot } from '../ai-enrichment-worker/ordbokene-expression-context.ts';
const article = { article_id: 123, lemmas: [{ lemma: 'være glad i', paradigm_info: [
  { standardisation: 'REGISTERED', tags: ['EXPR'] }] }], body: { definitions: [
  { type_: 'definition', elements: [{ type_: 'explanation', content: 'holde av', items: [] },
  { type_: 'example', quote: { content: 'Jeg er glad i deg.', items: [] } },
  { type_: 'sub_article', article: { body: { definitions: [
    { type_: 'explanation', content: 'wrong nested meaning', items: [] }] } } }] }] } };
async function stamp(payload: any) {
 const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify(payload)));
 return { fetched_at: '2026-11-21T10:00:00Z',
 json_sha256: Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, '0')).join('') };
}
test('fresh own article supplies own definitions/examples and optional initial å', async () => {
 const expected = await stamp(article);
 const c = await ownExpressionSnapshot(article, '123', 'å være glad i', expected.fetched_at, expected);
 assert.deepEqual(c.definitions, ['holde av']);
 assert.deepEqual(c.examples, ['Jeg er glad i deg.']);
 assert.deepEqual(c.snapshot, expected);
});
test('changed snapshot is rejected', async () => {
 const expected = await stamp(article);
 await assert.rejects(() => ownExpressionSnapshot(article, '123', 'være glad i', '2000-01-01', expected),
 /SNAPSHOT_CHANGED/);
});
test('another expression cannot borrow the article', async () => {
 const expected = await stamp(article);
 await assert.rejects(() => ownExpressionSnapshot(article, '123', 'være glad til', expected.fetched_at, expected),
 /IDENTITY_CHANGED/);
});
