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

// realistic NAOB pages (the shapes the parsers read): a listing with a candidate, NAOB's normal "no hit", an article,
// and a service page that answers HTTP 200
const LISTING = '<!doctype html><h3><a class="page_wordLink_a" href="/ordbok/lys_1">lys</a></h3><div class="page_shortHtml_b"><div class="shortform"><span class="ordklasse-shortform">substantiv</span></div></div>';
const NO_HIT = '<!doctype html><main><p>0 treff i artikler</p></main>';
const ARTICLE = '<!doctype html><h1><span class="oppslagsord">lys</span></h1><p>BETYDNING OG BRUK</p>';
const SERVICE = '<!doctype html><html><head><script id="__NEXT_DATA__">{}</script></head><body>Midlertidig utilgjengelig</body></html>';

function naobDb(kind: 'naob_search' | 'naob_page', stored: { html: string; fetched_at: string } | null) {
  const box = { current: stored ? { ...stored } : null as null | { html: string; fetched_at: string }, saves: 0 };
  const db = fakeDb({ [kind]: () => box.current ? { rows: [{ k: 1, content_sha256: box.current.html }], meta: { ...box.current } } : { rows: [] } });
  const rpc = db.client.rpc;
  db.client.rpc = async (name: string, args: any) => {
    if (name === 'd10_naob_search_cache_put_v1') { box.saves++; box.current = { html: args.p_html, fetched_at: '2026-12-10T12:30:00Z' }; }
    return rpc(name, args);
  };
  const from = db.client.from;
  db.client.from = (t: string) => { const b = from(t); b.upsert = async (r: any) => { box.saves++; box.current = { html: r.html, fetched_at: '2026-12-10T12:30:00Z' }; return { error: null }; }; return b; };
  return { db, box };
}
const word = () => ({ kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', basisManifest: [] }) as any;
const OLD = '2026-12-09T08:00:00Z';   // before the job: the snapshot is fetched again for this analysis

test('NAOB search: the same listing fetched again is recorded from the stored page; a recognized "no hit" is a snapshot', async () => {
  for (const html of [LISTING, NO_HIT]) {
    const { db, box } = naobDb('naob_search', { html, fetched_at: OLD });
    const c = word();
    net = async () => new Response(html, { status: 200 });
    const res = await W.cachedNaobFetch(db.client, c)('https://naob.no/s%C3%B8k?q=lys');
    assert.equal(await res.text(), html, 'the code parses the stored page');
    assert.equal(box.saves, 1);
    assert.equal(c.basisManifest.filter((x: any) => x.kind === 'naob_search').length, 1, 'the snapshot (also "no hit") is in the basis');
  }
  net = null;
});

test('NAOB, HTTP 200 with a service page over a filled cache: technical, the good snapshot stays (article and search)', async () => {
  for (const [kind, url, good] of [['naob_search', 'https://naob.no/s%C3%B8k?q=lys', LISTING], ['naob_page', 'https://naob.no/ordbok/lys_1', ARTICLE]] as const) {
    for (const failing of [async () => new Response(SERVICE, { status: 200 }), async () => new Response('', { status: 200 }),
      async () => { throw new TypeError('fetch failed'); }, async () => new Response('busy', { status: 503 })]) {
      const { db, box } = naobDb(kind, { html: good, fetched_at: OLD });
      const c = word();
      net = failing as any;
      await assert.rejects(W.cachedNaobFetch(db.client, c)(url), /SOURCE_CHECK_INCOMPLETE/, kind);
      assert.equal(box.saves, 0, kind + ': nothing saved');
      assert.equal(box.current!.html, good, kind + ': the last good snapshot stays');
      assert.equal(c.basisManifest.length, 0, kind + ': no basis from a failed answer');
    }
  }
  net = null;
});

test('NAOB: a service page stored earlier is no snapshot - it is fetched again, and a recognized answer replaces it', async () => {
  const { db, box } = naobDb('naob_page', { html: SERVICE, fetched_at: '2026-12-10T12:10:00Z' });   // fresh, but not an article
  const c = word();
  net = async () => new Response(ARTICLE, { status: 200 });
  assert.match(await (await W.cachedNaobFetch(db.client, c)('https://naob.no/ordbok/lys_1')).text(), /oppslagsord/);
  assert.equal(box.saves, 1);
  net = null;
});

test('NAOB article page: stored by slug (normalized_key) and read back from the database', async () => {
  let row: any = null;
  const db = fakeDb({ naob_page: () => row ? { rows: [{ slug: 'lys_1', content_sha256: 'h' }], meta: { html: row.html, fetched_at: row.fetched_at } } : { rows: [] } });
  const c = word();
  net = async () => new Response(ARTICLE, { status: 200 });
  const from = db.client.from;
  db.client.from = (t: string) => { const b = from(t); b.upsert = async (r: any) => { row = r; db.calls.push({ name: 'upsert:' + t, args: r }); return { error: null }; }; return b; };
  const res = await W.cachedNaobFetch(db.client, c)('https://naob.no/ordbok/lys_1');
  assert.match(await res.text(), /oppslagsord/);
  assert.equal(db.calls.find((x) => x.name === 'upsert:naob_article_cache')!.args.normalized_key, 'lys_1');
  assert.deepEqual(c.basisManifest.map((x: any) => x.kind), ['naob_page']);
  net = null;
});

// ---- Lexin_ru through the loader: a word without an Ordbøkene article and without own sources - the answer decides
const LEXIN_HIT = { result: [[{ id: 1, type: 'E-lem', text: 'lys' }, { id: 1, type: 'E-kat', text: 'substantiv' }, { id: 1, type: 'Ru-lem', text: 'свет' }]] };
const noArticleEvidence = { Ordbokene: { status: 'partial', found: false, quality: 'not_found', evidence: { raw_preview: { dictionary_code: 'bm', pos: 'noun', article_ids: [] } } } };
function lexinLoaderDb(stored: unknown | null) {
  const box = { cached: stored as any, saves: 0 };
  const db = fakeDb({
    word_row: () => ({ rows: [{ id: 'w1', lemma: 'lys', pos: 'noun', homograph_key: '', dictionary_status: 'active', notes: null,
      verification_evidence: noArticleEvidence }], meta: { review_mark: null } }),
    card_ai_content: () => ({ rows: [{ translations: [], examples: [] }], meta: { translations: {}, examples: {} } }),
    word_card: () => ({ rows: [{ translations: [], examples: [] }] }),
    lexin_response: () => box.cached ? { rows: [{ query_key: 'lys', content_sha256: JSON.stringify(box.cached) }],
      meta: { response: box.cached, fetched_at: OLD } } : { rows: [] },
  });
  const rpc = db.client.rpc;
  db.client.rpc = async (n: string, a: any) => { if (n === 'd10_lexin_cache_put_v1') { box.saves++; box.cached = a.p_response; } return rpc(n, a); };
  return { db, box };
}

test('Lexin_ru on the admission path (loader): a recognized answer and a recognized "nothing found" are basis; a broken 200 is a technical retry', async () => {
  // 1. a hint received: the context is built, the answer is in the manifest of the admission
  let { db, box } = lexinLoaderDb(null);
  let c: any = { kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', verificationEvidence: noArticleEvidence };
  net = async () => new Response(JSON.stringify(LEXIN_HIT), { status: 200 });
  await W.loadLexemeContext(db.client, c, ['translation_ua', 'translation_en']);
  assert.match(JSON.parse(c.selectedContext).sources?.Lexin_ru ?? JSON.stringify(JSON.parse(c.selectedContext)), /свет/);
  assert.ok(c.basisManifest.some((x: any) => x.kind === 'lexin_response'), 'the hint decides the admission: basis');
  assert.equal(c.lexinRuOutcome.outcome, 'received'); assert.equal(c.lexinRuOutcome.basis, true);
  // 2. a recognized "nothing found": a refusal of the word on the strength of a confirmed absence, which is in the basis
  ({ db, box } = lexinLoaderDb(null));
  c = { kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', verificationEvidence: noArticleEvidence };
  net = async () => new Response('{"result":[]}', { status: 200 });
  await assert.rejects(W.loadLexemeContext(db.client, c, ['translation_ua', 'translation_en']), /NO_ARTICLE_SOURCE_CONTEXT_MISSING/);
  assert.equal(c.lexinRuOutcome.outcome, 'no_result');
  assert.ok(c.basisManifest.some((x: any) => x.kind === 'lexin_response'), 'the confirmed absence is the basis of the decision');
  // 3. HTTP 200 with a broken / empty / unknown body over a good stored answer: technical, never a refusal; nothing saved
  for (const body of ['{', '', '{}', '"ok"']) {
    ({ db, box } = lexinLoaderDb(LEXIN_HIT));
    c = { kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', verificationEvidence: noArticleEvidence };
    net = async () => new Response(body, { status: 200 });
    await assert.rejects(W.loadLexemeContext(db.client, c, ['translation_ua', 'translation_en']), /^SourceCheckIncomplete: SOURCE_CHECK_INCOMPLETE|SOURCE_CHECK_INCOMPLETE/);
    assert.equal(box.saves, 0, `body ${JSON.stringify(body)}: nothing saved`);
    assert.deepEqual(box.cached, LEXIN_HIT, 'the good answer stays');
    assert.equal(c.lexinRuOutcome.outcome, 'source_unavailable');
  }
  net = null;
});

test('Lexin_ru elsewhere: the outcome and the SHA of the hint actually passed; the read is not basis by itself', async () => {
  for (const [name, body, outcome] of [['answered', JSON.stringify(LEXIN_HIT), 'received'], ['empty', '[]', 'no_result'], ['broken', '{', 'source_unavailable']] as const) {
    const { db } = lexinLoaderDb(null);
    net = async () => new Response(body, { status: 200 });
    const c: any = { kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', basisManifest: [] };
    const hint = await W.lexinRuHintOf(db.client, c);
    assert.equal(c.lexinRuOutcome.outcome, outcome, name);
    assert.equal(c.lexinRuOutcome.sha256 === null, hint === null, name + ': the SHA is the hint actually passed');
    assert.equal(c.basisManifest.length, 0, name + ': only the admission path adds it to the basis');
  }
  net = null;
});

// ---- review 10.12 (second): only the supported Lexin formats; a contradictory NAOB listing is never "empty"
const R = await import('../ai-enrichment-worker/source-page-recognition.ts');

test('Lexin answer: only the supported formats are recognized; [] and {"result":[]} alone are "empty"', () => {
  assert.equal(R.lexinAnswer('[]')?.kind, 'empty');
  assert.equal(R.lexinAnswer('{"result":[]}')?.kind, 'empty');
  assert.equal(R.lexinAnswer(JSON.stringify(LEXIN_HIT))?.kind, 'answer');
  for (const body of ['', '{', '{}', '"ok"', 'null', '{"data":[]}', '{"results":[]}', '{"result":[],"words":[]}', '[{}]', '[[]]',
    '{"result":[[{}]]}', '{"result":[[{"id":1}]]}', '{"result":[[{"type":"E-lem","text":"lys"}]]}', '{"result":[{"id":1,"type":"E-lem"}]}',
    '{"result":[[{"id":1,"type":"E-lem","text":5}]]}']) {
    assert.equal(R.lexinAnswer(body), null, `not recognized: ${body}`);
  }
});

test('Lexin_ru on the admission path: {"data":[]} and [{}] with HTTP 200 are a technical retry, never a refusal; the good answer stays', async () => {
  for (const body of ['{"data":[]}', '[{}]', '{"result":[[{"id":1}]]}']) {
    const { db, box } = lexinLoaderDb(LEXIN_HIT);
    const c: any = { kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', verificationEvidence: noArticleEvidence };
    net = async () => new Response(body, { status: 200 });
    await assert.rejects(W.loadLexemeContext(db.client, c, ['translation_ua', 'translation_en']), (e: any) =>
      /SOURCE_CHECK_INCOMPLETE/.test(String(e?.message)) && !/NO_ARTICLE_SOURCE_CONTEXT_MISSING/.test(String(e?.message)));
    assert.equal(box.saves, 0, `${body}: nothing saved`);
    assert.deepEqual(box.cached, LEXIN_HIT);
    assert.equal(c.lexinRuOutcome.outcome, 'source_unavailable');
  }
  net = null;
});

test('NAOB search: «finnes ikke som oppslagsord» with «3 treff i artikler» and no readable candidate is not "empty": technical, the snapshot stays', () => {
  const contradictory = '<!doctype html><p>lys finnes ikke som oppslagsord</p><p>3 treff i artikler</p>';
  const headwordOnly = '<!doctype html><p>lys finnes ikke som oppslagsord</p>';
  const zeroAndPositive = '<!doctype html><p>0 treff i artikler</p><p>2 treff i eksempler</p>';
  assert.equal(R.naobSearchPage(contradictory), null);
  assert.equal(R.naobSearchPage(headwordOnly), null, 'no headword alone does not exclude hits inside articles');
  assert.equal(R.naobSearchPage(zeroAndPositive), null);
  assert.equal(R.naobSearchPage(NO_HIT), 'empty');
  assert.equal(R.naobSearchPage(LISTING), 'hits');
});

test('NAOB search, HTTP 200 with the contradictory listing over a good snapshot: SOURCE_CHECK_INCOMPLETE, nothing saved', async () => {
  const { db, box } = naobDb('naob_search', { html: LISTING, fetched_at: OLD });
  const c = word();
  net = async () => new Response('<!doctype html><p>lys finnes ikke som oppslagsord</p><p>3 treff i artikler</p>', { status: 200 });
  await assert.rejects(W.cachedNaobFetch(db.client, c)('https://naob.no/s%C3%B8k?q=lys'), /SOURCE_CHECK_INCOMPLETE/);
  assert.equal(box.saves, 0); assert.equal(box.current!.html, LISTING); assert.equal(c.basisManifest.length, 0);
  net = null;
});

test('Lexin_ru on the admission path: HTTP 200 with an empty result and an error field is source_unavailable; the good answer stays', async () => {
  for (const body of ['{"result":[],"error":"temporarily unavailable"}', '{"result":[],"x":1}', '{"result":[],"status":"down"}']) {
    assert.equal(R.lexinAnswer(body), null, body);
    const { db, box } = lexinLoaderDb(LEXIN_HIT);
    const c: any = { kind: 'lexeme', id: 'w1', lemma: 'lys', pos: 'noun', jobId: 'j1', verificationEvidence: noArticleEvidence };
    net = async () => new Response(body, { status: 200 });
    await assert.rejects(W.loadLexemeContext(db.client, c, ['translation_ua', 'translation_en']), (e: any) =>
      /SOURCE_CHECK_INCOMPLETE/.test(String(e?.message)) && !/NO_ARTICLE_SOURCE_CONTEXT_MISSING/.test(String(e?.message)));
    assert.equal(c.lexinRuOutcome.outcome, 'source_unavailable', body);
    assert.equal(box.saves, 0); assert.deepEqual(box.cached, LEXIN_HIT, 'the good answer stays');
  }
  net = null;
  assert.equal(R.lexinAnswer('{"result":[]}')?.kind, 'empty', 'the agreed empty object answer');
});
