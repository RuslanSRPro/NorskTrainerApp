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
  // C-1207-01: the head word is always looked up now - an empty search keeps the test offline
  await assert.rejects(() => refreshNaobExpressionProof(db(true), 'være glad i', 'job', [], async () => ''),
    /NAOB_EXPRESSION_REFRESH_FAILED/);
});
test('legacy family slugs still locate pages and must be refreshed', async () => {
  await assert.rejects(() => refreshNaobExpressionProof(db(), 'være glad i', 'job', ['glad'], async () => ''),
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
  const result = await refreshNaobExpressionProof(client, 'å være glad i', 'job', [], async () => '');
  assert.deepEqual(result?.slugs, ['glad']);
  assert.equal(result?.records[0].source_html_sha256, stamp.source_html_sha256);
  assert.deepEqual(calls, ['naob-structure-extractor']);
});

// C-1207-01b: one NAOB search per head word per analysis; the expression's own rows elsewhere are marked when it is found
test('the head word search is read once per analysis and reused by the next expression', async () => {
  const { naobHeadWordAnswer } = await import('../lexical-worker/naob-expression-proof.ts');
  const store = new Map<string, unknown>();
  const db = { rpc: async (name: string, args: any) => {
    if (name === 'd10_naob_search_listing_get_v1') return { data: store.get(args.p_query) ?? null, error: null };
    if (name === 'd10_naob_search_listing_put_v1') { store.set(args.p_query, args.p_answer); return { data: null, error: null }; }
    return { data: null, error: null };
  } };
  let searches = 0;
  const html = '<a class="page_wordLink__x" href="/ordbok/fare_1">fare</a></h3><div class="page_shortHtml__x"><div class="shortform">' +
    '<span class="ordklasse-shortform">verb</span>';
  const search = async () => { searches++; return html; };
  const first = await naobHeadWordAnswer(db, 'fare', '2026-12-07T10:00:00Z', search);
  const second = await naobHeadWordAnswer(db, 'fare', '2026-12-07T10:00:00Z', search);
  assert.equal(searches, 1);
  assert.deepEqual(second, first);
  assert.deepEqual(first.entries.map((e: any) => [e.slug, e.pos]), [['fare_1', 'verb']]);
  // no store (read fails) -> the search itself answers
  const plain = await naobHeadWordAnswer({}, 'fare', '2026-12-07T10:00:00Z', search);
  assert.equal(searches, 2);
  assert.deepEqual(plain.entries.length, 1);
});

test('found again: only this expression\'s rows on other addresses are marked, once per found snapshot', async () => {
  const { supersedeMovedExpressionRows } = await import('../lexical-worker/naob-expression-proof.ts');
  const calls: any[] = [];
  const db = { rpc: async (name: string, args: any) => { calls.push({ name, args }); return { data: 1, error: null }; } };
  await supersedeMovedExpressionRows(db, 'å fare feil', [
    { slug: 'fare_1', source_html_sha256: 'sha1' }, { slug: 'fare_1', source_html_sha256: 'sha1' }, { slug: 'x' }]);
  assert.deepEqual(calls.map((c) => [c.name, c.args.p_found_slug, c.args.p_found_sha, c.args.p_forms]),
    [['d10_naob_supersede_expression_rows_v1', 'fare_1', 'sha1', ['fare feil', 'å fare feil']]]);
});

// C-1207-01c (query 1022): the explanation of «være blå for» stands in blå_1 as «være/bli blå for» - the same expression
// by its spellings is the basis; another expression of that article is not
test('a confirmed article\'s row of the same expression under another spelling becomes the explanation', async () => {
  const q = await import('../ai-enrichment-worker/expression-quality.ts');
  const row = { lemma: 'være blå for', raw_sources: { source: 'NAOB', source_type: 'uttrykk',
    glosses: [{ type: 'reference', gloss: 'se blå', naob_form: 'være blå for', slug: 'være_1' }] },
    naob_reference_glosses: [
      { naob_slug: 'blå_1', anchor_id: '52840811', expression_lemma: 'være/bli blå for', gloss_text: 'prøve forgjeves på; bli forhindret i',
        gloss_type: 'direct', context_label: null, via_proof: true },
      { naob_slug: 'blå_1', anchor_id: '1', expression_lemma: 'slå gul og blå', gloss_text: 'slå hardt', gloss_type: 'direct', context_label: null },
    ] };
  assert.deepEqual(q.naobReferenceDefinitions(row).map((d: any) => [d.slug, d.gloss]),
    [['blå_1', 'prøve forgjeves på; bli forhindret i']]);
});
