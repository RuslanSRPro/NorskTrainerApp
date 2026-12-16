// C-1216-18 (D113): the Lexin order and canonical text are decided before the AI chains, only for dictionary rows, and an
// unchanged set of variants keeps its decision through every refresh, technical failure and repeated run.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fakeTables, post } from './helpers/fake-tables.mts';
(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://x', SUPABASE_SERVICE_ROLE_KEY: 's', GEMINI_API_KEY: 'k' } as Record<string, string>)[k];
let model: (items: any[]) => unknown = () => []; let calls = 0;
(globalThis as any).fetch = async (_u: unknown, init: any) => { calls++;
  const p = JSON.parse(init.body).contents[0].parts[0].text as string; const at = p.search(/\[\s*\{\s*"ref": 0/);
  let items: any[] = []; for (let end = p.indexOf(']', at); end > 0; end = p.indexOf(']', end + 1)) try { items = JSON.parse(p.slice(at, end + 1)); break; } catch { /* longer */ }
  const out = model(items); if (out instanceof Response) return out;
  return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: JSON.stringify(out) }] } }] })); };
const { carryLexinOrder, REORDER_RUN_ID } = await import('../_shared/lexin-order.ts');
await import('../translation-canonicalization-worker/index.ts'); const canonicalize = (globalThis as any).__served;
await import('../translation-aspect-reorder-worker/index.ts'); const reorder = (globalThis as any).__served;
let use: any = null; (globalThis as any).__fakeSupabase = { from: (t: string) => use.from(t), rpc: async (n: string, a: any) => use.rpc(n, a) };
const S = await import('../pipeline-supervisor/index.ts');

const row = (id: string, translation: string, rank: number, extra: Record<string, unknown> = {}) => ({ id, lexeme_id: 'L', expression_id: null, language_code: 'uk', translation,
  translation_type: 'primary', translation_rank: rank, source: 'lexin', source_entry_id: 1, sense_rank: 1, canonical_translation: null, canonicalization_metadata: null,
  aspect_reorder_run: null, aspect_reorder_note: null, ...extra });
const lexemes = [{ id: 'L', lemma: 'slukke', pos: 'verb' }];
const order = (rows: any[]) => [...rows].sort((a, b) => a.translation_rank - b.translation_rank).map((r) => r.translation);
const raw = () => [row('', 'затамовувати', 1), row('', 'гасити', 2), row('', 'загасити', 3)].map(({ id, ...r }) => r);
const stored = (run: string | null) => [row('1', 'гасити', 1, { aspect_reorder_run: run, canonical_translation: 'гасити' }), row('2', 'загасити', 2, { aspect_reorder_run: run }), row('3', 'затамовувати', 3, { aspect_reorder_run: run })];

test('refresh: the same variants keep their order, mark and canonical text', () => {
  const r = carryLexinOrder(raw(), stored(REORDER_RUN_ID));
  assert.deepEqual(order(r.rows), ['гасити', 'загасити', 'затамовувати']); assert.equal(r.kept, 1);
  assert.ok(r.rows.every((x) => x.aspect_reorder_run === REORDER_RUN_ID)); assert.equal(r.rows.find((x) => x.translation === 'гасити')!.canonical_translation, 'гасити');
});
test('refresh: a decision of an older version keeps the order but is asked again', () => {
  const r = carryLexinOrder(raw(), stored('aspect-reorder-v2-batched-2026-08-20'));
  assert.deepEqual(order(r.rows), ['гасити', 'загасити', 'затамовувати']); assert.ok(r.rows.every((x) => x.aspect_reorder_run === null));
});
test('refresh: another set of variants, another sense or broken ranks -> the raw order of Lexin', () => {
  for (const old of [stored(REORDER_RUN_ID).slice(1), [...stored(REORDER_RUN_ID), row('4', 'тушити', 4)], stored(REORDER_RUN_ID).map((x) => ({ ...x, sense_rank: 2 })),
    stored(REORDER_RUN_ID).map((x) => ({ ...x, source_entry_id: 9 })), stored(REORDER_RUN_ID).map((x) => ({ ...x, translation_rank: 1 })), []])
    { const r = carryLexinOrder(raw(), old); assert.deepEqual(order(r.rows), ['затамовувати', 'гасити', 'загасити']); assert.equal(r.kept, 0); assert.ok(r.rows.every((x) => !x.aspect_reorder_run)); }
});

test('reorder: AI rows are never ranked, the dictionary rows are', async () => {
  const ai = [row('a1', 'надійний', 1, { source: 'ai_fallback', source_entry_id: null }), row('a2', 'традиційний', 2, { source: 'ai_fallback', source_entry_id: null })];
  const db = fakeTables({ entity_translations: [row('1', 'загасити', 1), row('2', 'гасити', 2), ...ai], lexemes }); use = db.client; calls = 0;
  model = (items) => items.map((x) => ({ ref: x.ref, ordered_variants: [...x.variants].reverse(), is_synonym_cluster: false, reasoning: 'r' }));
  const r = await (await reorder(post({ lexemeIds: ['L'] }))).json();
  assert.equal(r.processed_groups, 1);
  assert.deepEqual(order(db.tables.entity_translations.filter((x) => x.source === 'lexin')), ['гасити', 'загасити']);
  assert.deepEqual(db.tables.entity_translations.filter((x) => x.source === 'ai_fallback').map((x) => [x.translation_rank, x.aspect_reorder_run]), [[1, null], [2, null]]);
});
test('reorder: a failed model call or a failed write changes nothing and is reported; the next run finishes it', async () => {
  const start = () => [row('1', 'загасити', 1), row('2', 'гасити', 2), row('3', 'тушити', 3)]; const answer = (items: any[]) => items.map((x) => ({ ref: x.ref, ordered_variants: ['гасити', 'тушити', 'загасити'], is_synonym_cluster: false, reasoning: 'r' }));
  let n = 0;
  for (const [m, fail] of [[() => new Response('busy', { status: 503 }), null], [answer, (_t: string, p: any) => 'translation_rank' in p && ++n === 2 ? 'connection reset' : null],
    [answer, (_t: string, p: any) => 'aspect_reorder_run' in p ? 'connection reset' : null]] as const) {
    n = 0; const opts: any = { failUpdate: fail ?? undefined }; const db = fakeTables({ entity_translations: start(), lexemes }, opts); use = db.client; model = m as any;
    const r = await (await reorder(post({ lexemeIds: ['L'] }))).json();
    assert.equal(r.failed, 1, JSON.stringify(r)); assert.equal(r.results[0].action, 'failed');
    assert.ok(db.tables.entity_translations.every((x) => x.aspect_reorder_run === null), 'the group stays open');
    if (!(m === answer && n === 0)) assert.deepEqual(order(db.tables.entity_translations), ['загасити', 'гасити', 'тушити'], 'no half-written order');
    opts.failUpdate = undefined; model = answer; await reorder(post({ lexemeIds: ['L'] }));
    assert.deepEqual(order(db.tables.entity_translations), ['гасити', 'тушити', 'загасити']);
  }
});
test('canonical text: the approved text of an AI row is not cut; a decided Lexin row is not asked again by the forced pass', async () => {
  const db = fakeTables({ entity_translations: [row('a', 'місце, звідки видно', 1, { source: 'ai_fallback', source_entry_id: null }), row('b', 'здати, здавати', 1)], lexemes }); use = db.client; calls = 0;
  model = (items) => items.map((x) => ({ ref: x.ref, selected: x.candidates[1], reason: 'imperfective_preferred' }));
  await canonicalize(post({ lexeme_ids: ['L'], dry_run: false, force_recanonicalize: true }));
  assert.deepEqual(db.tables.entity_translations.map((x) => x.canonical_translation), [null, 'здавати']); assert.equal(calls, 1);
  model = (items) => items.map((x) => ({ ref: x.ref, selected: x.candidates[0], reason: 'common_headword' }));
  await canonicalize(post({ lexeme_ids: ['L'], dry_run: false, force_recanonicalize: true }));
  assert.equal(calls, 1, 'the same candidates, the same version'); assert.equal(db.tables.entity_translations[1].canonical_translation, 'здавати');
  db.tables.entity_translations[1].translation = 'здати, здавати, скласти';
  await canonicalize(post({ lexeme_ids: ['L'], dry_run: false, force_recanonicalize: true }));
  assert.equal(calls, 2, 'other candidates are a new question');
  delete db.tables.entity_translations[1].canonicalization_metadata.version;
  await canonicalize(post({ lexeme_ids: ['L'], dry_run: false, force_recanonicalize: true })); assert.equal(calls, 3, 'a decision of the broken prompt is asked again');
});

const supervisor = readFileSync(new URL('../pipeline-supervisor/index.ts', import.meta.url), 'utf8');
const sql = readFileSync(new URL('../../migrations/20261217100000_d10_c1216_18_order_before_ai.sql', import.meta.url), 'utf8');
const list = supervisor.slice(supervisor.indexOf('const ENRICHMENT_CHAINS = ['), supervisor.indexOf('] as const;', supervisor.indexOf('const ENRICHMENT_CHAINS = [')));
const chains = list.split('\n').map((l) => l.trim().match(/^'([a-z_]+)',/)?.[1]).filter(Boolean) as string[];
test('chains: Lexin read -> order -> canonical text -> AI -> examples; the progress table has the same indexes', () => {
  const at = (c: string) => { const i = chains.indexOf(c); assert.ok(i >= 0, c); return i; };
  const want = ['lexeme_translation', 'translation_reorder', 'translation_canonicalization', 'expression_ai_fallback', 'authoritative_ai_fallback', 'lexin_example_translation'].map(at);
  assert.deepEqual(want, [...want].sort((a, b) => a - b)); assert.equal(new Set(chains).size, 12);
  for (const m of sql.matchAll(/\('((?:translation|expression|authoritative)_[a-z_]+)', (\d+)\)/g)) assert.equal(at(m[1]), Number(m[2]), m[1]);
});
test('a job saved under the old order skips none of the moved chains and is moved once', () => {
  const old = ['ordbokene', 'naob', 'naob_synonyms', 'lexeme_translation', 'expression_translation', 'authoritative', 'expression_ai_fallback', 'authoritative_ai_fallback',
    'translation_reorder', 'translation_canonicalization', 'forms', 'lexin_example_translation'];
  for (let i = 0; i <= 12; i++) {
    const offsets = { expression_ai_fallback: 40 }; const s = S.withCurrentChainOrder({ stage: 'enrichment', enrichment_chain_index: i, enrichment_offsets: offsets });
    const left = old.slice(i), will = chains.slice(s.enrichment_chain_index);
    for (const c of left) assert.ok(will.includes(c), `old index ${i}: ${c} is still to run`);
    assert.equal(s.enrichment_offsets.expression_ai_fallback, 40, 'the finished pages are kept');
    const again = S.withCurrentChainOrder({ ...s, enrichment_chain_index: 9 }); assert.equal(again.enrichment_chain_index, 9, 'a moved state is not moved again');
  }
});
