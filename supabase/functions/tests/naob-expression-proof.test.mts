import test from 'node:test';
import assert from 'node:assert/strict';
import { refreshNaobExpressionProof } from '../lexical-worker/naob-expression-proof.ts';
const db = (fail = false) => ({
  from(table: string) {
    const q: any = { select: () => q, eq: () => q, ilike: () => q,
      single: async () => ({ data: { created_at: '2026-11-21T10:00:00Z' } }),
      limit: async () => ({ data: table === 'naob_expression_glosses' && fail ? [{ naob_slug: 'glad' }] : [] }) };
    return q;
  },
  functions: { invoke: async () => ({ error: new Error('offline') }) },
});
test('no known source record: no fabricated registration', async () => {
  assert.equal(await refreshNaobExpressionProof(db(), 'å være glad i', 'job', [], async () => ''), null);
});
test('refresh failure does not confirm stale cached expression', async () => {
  await assert.rejects(() => refreshNaobExpressionProof(db(true), 'være glad i', 'job'),
    /NAOB_EXPRESSION_REFRESH_FAILED/);
});
test('legacy family slugs still locate pages and must be refreshed', async () => {
  await assert.rejects(() => refreshNaobExpressionProof(db(), 'være glad i', 'job', ['glad']),
    /NAOB_EXPRESSION_REFRESH_FAILED/);
});

test('own expression confirms from a fresh matching snapshot without family ownership', async () => {
  const { naobSnapshot } = await import('../_shared/naob-snapshot.ts');
  const html = '<div id="52901743">være glad i</div>';
  const at = '2026-11-21T11:00:00Z';
  const stamp = await naobSnapshot(html, at);
  const calls: string[] = [];
  const client = {
    from(table: string) {
      let proof = false;
      const q: any = {
        select: () => q, ilike: () => q, is: () => q,
        eq: (name: string) => { if (name === 'source_html_sha256') proof = true; return q; },
        single: async () => ({ data: table === 'lexeme_processing_jobs'
          ? { created_at: '2026-11-21T10:00:00Z' } : { html, fetched_at: at, url: 'https://naob.no/ordbok/glad' } }),
        limit: async () => ({ data: proof
          ? [{ expression_lemma: 'være glad i', anchor_id: '52901743', anchor_id_source: 'naob', ...stamp }]
          : [{ naob_slug: 'glad' }] }),
      };
      return q;
    },
    rpc: async () => ({ data: true }),
    functions: { invoke: async (name: string) => { calls.push(name); return { data: { ok: true, results: [] } }; } },
  };
  const result = await refreshNaobExpressionProof(client, 'å være glad i', 'job');
  assert.deepEqual(result?.slugs, ['glad']);
  assert.equal(result?.records[0].source_html_sha256, stamp.source_html_sha256);
  assert.deepEqual(calls, ['naob-structure-extractor']);
});
