// C-1207-19 stage B (worker side): the reads that complete a card's context after the loader (example forms of
// attachExampleSourceContext, the earlier main sense of withPreviousMainSense) land in the card's manifest and reach the
// guarded publication - also on the "example only" path; the NAOB search / article pages are read from the database
// snapshots (the code parses exactly the stored page whose fingerprint is recorded; a failed fetch is technical and
// never replaces the last good snapshot); the Lexin_ru outcome and the SHA of the hint actually passed are recorded.
// The SQL side (every change stops the write): c1207-19b-word-guard-pg.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-19b-word-guard.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';

let net: ((url: string, init?: any) => Promise<Response>) | null = null;
(globalThis as any).fetch = (u: any, init?: any) => net ? net(String(u), init) : Promise.reject(new Error('network call is forbidden in this test'));
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'test-key', GEMINI_API_KEY: 'test-key' } as Record<string, string>)[k];
const W = await import('../ai-enrichment-worker/index.ts');
const { attachExampleSourceContext } = await import('../ai-enrichment-worker/example-source-context.ts');
const { recordRead, applyRefreshed } = await import('../ai-enrichment-worker/basis-manifest.ts');

// a fake database: d10_basis_read_v1 answers from `state` (rows + meta per kind), every other rpc is recorded
function fakeDb(state: Record<string, (args: any) => { rows: any[]; meta?: any }>, jobStart = '2026-12-10T12:00:00Z') {
  const calls: Array<{ name: string; args: any }> = [];
  const rpc = async (name: string, args: any) => {
    calls.push({ name, args });
    if (name === 'd10_basis_read_v1') {
      const f = state[args.p_kind];
      const r = f ? f(args.p_args) : { rows: [] };
      return { data: { kind: args.p_kind, args: args.p_args, rows: r.rows, meta: r.meta ?? null, fp: 'fp-' + args.p_kind + ':' + JSON.stringify(r.rows) }, error: null };
    }
    if (name === 'd10_publish_expression_guarded_v1') return { data: { ok: true, refreshed: [] }, error: null };
    return { data: null, error: null };
  };
  const from = (table: string) => {
    const b: any = { select: () => b, eq: () => b, maybeSingle: async () => ({ data: table === 'lexeme_processing_jobs' ? { created_at: jobStart } : null, error: null }),
      upsert: async (row: any) => { calls.push({ name: `upsert:${table}`, args: row }); return { error: null }; } };
    return b;
  };
  return { calls, client: { rpc, from } as any };
}

test('expression, example only: the forms (expression_root) and the earlier main sense read after the loader reach the guarded publication', async () => {
  const state: Record<string, (a: any) => { rows: any[]; meta?: any }> = {
    expression_row: () => ({ rows: [{ id: 'e1', lemma: 'som et tent lys', raw_sources: {}, verification_evidence: {} }] }),
    card_content: () => ({ rows: [{ translations: [], examples: [] }] }),
    card_ai_content: () => ({ rows: [{ translations: [{ id: 't1', language_code: 'uk', translation: 'x', translation_type: 'expression_primary',
      translation_rank: 1, enrichment_evidence: { sense_ref: '1' } }], examples: [] }], meta: { translations: { t1: '2026-12-01' }, examples: {} } }),
    component_forms: () => ({ rows: [{ expression_id: 'e1', root_lexeme_id: 'r1', lemma: 'lys', pos: 'noun', article_id: 36300,
      form_key: 'noun_singular_definite', primary_values: ['lyset'], alternative_values: [] }] }),
  };
  const db = fakeDb(state);
  const c: any = { kind: 'expression', id: 'e1', lemma: 'som et tent lys', pos: 'expression', jobId: 'j1' };
  await W.loadExpressionContext(db.client, c);
  const reader = (x: any) => x.basisManifest ? (k: string, a: any, code: string) => (async () => {
    const { data } = await db.client.rpc('d10_basis_read_v1', { p_kind: k, p_args: a });
    recordRead(x.basisManifest, { kind: k, args: a, fp: data.fp });
    return { rows: data.rows, meta: data.meta };
  })() : null;
  await attachExampleSourceContext(db.client, [{ candidate: c, missing: ['example'] }], reader as any);
  await W.withPreviousMainSense(db.client, c);
  assert.equal(JSON.parse(c.selectedContext).example_morphology.via, 'expression_root', 'the forms come from the read');
  const ex = { example_text: 'Han satt som et tent lys.', translation_uk: 'x', enrichment_evidence: {} };
  const r = await W.publishExpressionGuarded(db.client, c, 'example_v1', null, ex);
  assert.equal(r.error, null);
  const sent = db.calls.find((x) => x.name === 'd10_publish_expression_guarded_v1')!.args;
  const kinds = sent.p_manifest.map((x: any) => x.kind);
  assert.ok(kinds.includes('component_forms'), 'the forms read is in the published manifest: ' + kinds.join(','));
  assert.ok(kinds.includes('card_ai_content'), 'the AI content (earlier main sense) read is in the published manifest');
  assert.equal(sent.p_variant, 'example_v1');
});

test('applyRefreshed: a later write of the same call compares with its own result; recordRead keeps one entry per read', () => {
  const m: any[] = [];
  recordRead(m, { kind: 'card_ai_content', args: { lexeme_id: 'w', x: 1 }, fp: 'a' });
  recordRead(m, { kind: 'card_ai_content', args: { x: 1, lexeme_id: 'w' }, fp: 'b' });
  assert.deepEqual(m, [{ kind: 'card_ai_content', args: { lexeme_id: 'w', x: 1 }, fp: 'b' }]);
  applyRefreshed(m, [{ kind: 'card_ai_content', args: { x: 1, lexeme_id: 'w' }, fp: 'c' }, { kind: 'other', args: {}, fp: 'z' }]);
  assert.deepEqual(m.map((x) => x.fp), ['c']);
});

test('NAOB search key: the normalized query and every parameter that changes the listing', () => {
  assert.equal(W.naobSearchKey('https://naob.no/s%C3%B8k?q=Lys'), W.naobSearchKey('https://naob.no/s%C3%B8k?q=%20lys%20'));
  assert.notEqual(W.naobSearchKey('https://naob.no/s%C3%B8k?q=lys'), W.naobSearchKey('https://naob.no/s%C3%B8k?q=lys&ordklasse=verb'));
});

test('NAOB search: the same listing fetched again is recorded from the stored page; a failure after a good search is technical and keeps the snapshot', async () => {
  const stored = { html: '<!doctype html><ul>lys_1</ul>', fetched_at: '2026-12-09T08:00:00Z' };   // before the job: fetched again
  let current = { ...stored };
  const db = fakeDb({ naob_search: () => ({ rows: [{ query_key: 'k', content_sha256: current.html }], meta: { ...current } }) });
  const origRpc = db.client.rpc;
  db.client.rpc = async (name: string, args: any) => {
    if (name === 'd10_naob_search_cache_put_v1') { current = { html: args.p_html, fetched_at: '2026-12-10T12:30:00Z' }; }
    return origRpc(name, args);
  };
  const c: any = { kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', basisManifest: [] };
  const url = 'https://naob.no/s%C3%B8k?q=lys';
  // 1. the same listing again (new fetch time): stored, read back, the page parsed is the stored one, recorded
  net = async () => new Response(stored.html, { status: 200 });
  const res = await W.cachedNaobFetch(db.client, c)(url);
  assert.equal(await res.text(), stored.html);
  assert.equal(c.basisManifest.filter((x: any) => x.kind === 'naob_search').length, 1);
  const recorded = c.basisManifest.find((x: any) => x.kind === 'naob_search').fp;
  // 2. a temporary failure after the good search (snapshot outdated for a new job): technical, nothing stored
  current = { ...current, fetched_at: '2026-12-09T08:00:00Z' };
  const puts = () => db.calls.filter((x) => x.name === 'd10_naob_search_cache_put_v1').length;
  const before = puts();
  for (const failing of [async () => { throw new TypeError('fetch failed'); }, async () => new Response('busy', { status: 503 }),
    async () => new Response('not html at all', { status: 200 })]) {
    net = failing as any;
    await assert.rejects(W.cachedNaobFetch(db.client, c)(url), /SOURCE_CHECK_INCOMPLETE/);
  }
  assert.equal(puts(), before, 'a failed fetch never replaces the last good snapshot');
  assert.equal(current.html, stored.html);
  assert.equal(c.basisManifest.find((x: any) => x.kind === 'naob_search').fp, recorded, 'the manifest keeps the read the code used');
  net = null;
});

test('NAOB article page: stored by slug (normalized_key) and read back from the database', async () => {
  let row: any = null;
  const db = fakeDb({ naob_page: () => row ? { rows: [{ slug: 'lys_1', content_sha256: 'h' }], meta: { html: row.html, fetched_at: row.fetched_at } } : { rows: [] } });
  const c: any = { kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', basisManifest: [] };
  net = async () => new Response('<!doctype html><h1 class="oppslagsord">lys</h1>', { status: 200 });
  const from = db.client.from;
  db.client.from = (t: string) => { const b = from(t); b.upsert = async (r: any) => { row = r; db.calls.push({ name: 'upsert:' + t, args: r }); return { error: null }; }; return b; };
  const res = await W.cachedNaobFetch(db.client, c)('https://naob.no/ordbok/lys_1');
  assert.match(await res.text(), /oppslagsord/);
  const up = db.calls.find((x) => x.name === 'upsert:naob_article_cache')!.args;
  assert.equal(up.normalized_key, 'lys_1');
  assert.deepEqual(c.basisManifest.map((x: any) => x.kind), ['naob_page']);
  net = null;
});

test('Lexin_ru: received / no_result / source_unavailable with the SHA of the hint actually passed; the read is not basis by itself', async () => {
  const answer = [{ type: 'oppslag', text: 'lys', ord_klasse: 'subst' }];
  for (const [name, respond, outcome] of [
    ['answered', async () => new Response(JSON.stringify(answer), { status: 200 }), null],
    ['empty', async () => new Response('[]', { status: 200 }), 'no_result'],
    ['down', async () => { throw new TypeError('fetch failed'); }, 'source_unavailable'],
  ] as const) {
    let cached: any = null;
    const db = fakeDb({ lexin_response: () => cached ? { rows: [{ query_key: 'lys', content_sha256: 'x' }], meta: { response: cached, fetched_at: '2026-12-10T12:30:00Z' } } : { rows: [] } });
    const rpc = db.client.rpc;
    db.client.rpc = async (n: string, a: any) => { if (n === 'd10_lexin_cache_put_v1') cached = a.p_response; return rpc(n, a); };
    net = respond as any;
    const c: any = { kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', basisManifest: [] };
    const hint = await W.lexinRuHintOf(db.client, c);
    if (outcome) assert.equal(c.lexinRuOutcome.outcome, outcome, name);
    else assert.ok(['received', 'no_result'].includes(c.lexinRuOutcome.outcome), name);
    assert.equal(c.lexinRuOutcome.sha256 === null, hint === null, name + ': the SHA is the hint actually passed');
    assert.equal(c.lexinRuOutcome.basis, false);
    assert.equal(c.basisManifest.length, 0, name + ': only the admission path adds it to the basis');
    if (name === 'down') assert.equal(cached, null, 'a failed fetch stores nothing');
  }
  net = null;
});
