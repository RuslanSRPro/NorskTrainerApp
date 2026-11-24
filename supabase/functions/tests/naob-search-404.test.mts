// C-1123-24: a NAOB search answering 404 = no hits (empty page), not a failed expression check.
import test from 'node:test';
import assert from 'node:assert/strict';
import { register } from 'node:module';
register('data:text/javascript,' + encodeURIComponent(`
export async function resolve(specifier, context, next) {
  if (specifier.startsWith('https://esm.sh/') || specifier.startsWith('https://deno.land/')) {
    return { url: 'data:text/javascript,export const createClient=()=>{throw new Error("stub")};export const serve=()=>{}', shortCircuit: true };
  }
  return next(specifier, context);
}`));
const { naobSearchOrEmpty, refreshNaobExpressionProof } = await import('../lexical-worker/naob-expression-proof.ts');
const db = () => ({
  from(table: string) {
    const q: any = { select: () => q, eq: () => q, ilike: () => q,
      single: async () => ({ data: { created_at: '2026-11-24T19:00:00Z' } }),
      limit: async () => ({ data: [] }) };
    return q;
  },
  functions: { invoke: async () => ({ error: new Error('must not be called') }) },
});
const http = (status: number) => async () => { throw new Error(`HTTP ${status}`); };
test('404 from the NAOB search reads as an empty page', async () => {
  assert.equal(await naobSearchOrEmpty(http(404), 'https://naob.no/s%C3%B8k?q=x'), '');
});
test('other HTTP errors and network errors stay errors', async () => {
  await assert.rejects(() => naobSearchOrEmpty(http(500), 'u'), /HTTP 500/);
  await assert.rejects(() => naobSearchOrEmpty(http(429), 'u'), /HTTP 429/);
  await assert.rejects(() => naobSearchOrEmpty(async () => { throw new Error('network down'); }, 'u'), /network down/);
});
test('expression whose parent and phrase searches answer 404: no proof (null), no failed check', async () => {
  assert.equal(await refreshNaobExpressionProof(db(), 'gjøre seg godt av', 'job', [], http(404)), null);
});
test('a 500 from the search still fails the check (retry), as before', async () => {
  await assert.rejects(() => refreshNaobExpressionProof(db(), 'gjøre seg godt av', 'job', [], http(500)), /HTTP 500/);
});
