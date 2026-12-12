import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { LEXIN_AI_TRANSLATION_VERSION } from '../_shared/lexin-ai-translation-carry.ts';

const sample = JSON.parse(readFileSync(new URL('./fixtures/c1211-02-lexin-sense-sample.json', import.meta.url), 'utf8'));
(globalThis as any).Deno.env.get = (key: string) => ({ SUPABASE_URL: 'https://test.invalid', SUPABASE_SERVICE_ROLE_KEY: 'test' } as any)[key];
(globalThis as any).fetch = async () => { throw new Error('Unexpected network call'); };
await import('../lexin-enrichment-worker/index.ts');
const handler = (globalThis as any).__served;

function fixture(lemma = 'styr', extraEntry = false) {
  const group = structuredClone(sample.groups.find((g: any) => g.lemma === lemma));
  const cards = group.cards.map((c: any) => ({ ...c, id: `card-${c.key}`, lemma, pos: group.pos }));
  const nodes = group.lexin.map((n: any, i: number) => ({ ...n, id: n.entry, sub_id: i + 1 }));
  if (extraEntry) for (const [type, text] of Object.entries({ 'E-lem': 'styr', 'E-kat': 'substantiv',
    'E-mor': 'et styr styret styra styrene', 'N-def': 'bråk, spetakkel', 'Ukr-lem': 'галас' })) {
    nodes.push({ id: 99001, type, text, sub_id: nodes.length + 1 });
  }
  const tables: Record<string, any[]> = {
    lexemes: cards, ordbokene_article_cache: cards.flatMap((c: any) => c.articles.map((a: any) => ({
      dictionary_code: 'bm', article_id: a.id ?? a.article_id, payload: { body: { definitions: a.definitions } },
    }))), entity_translations: [], entity_definitions: [], entity_examples: [], expression_source_evidence: [], lexin_gloss_candidates: [],
  };
  const events: any[] = [];
  let failPrevious = false;
  let failTable: string | null = null;
  let answer: any = { result: [nodes] };
  const client = {
    async rpc(name: string, args: any) {
      const c = cards.find((c: any) => c.id === (args.p_lexeme_id ?? args.p_args?.lexeme_id));
      if (name === 'd10_homograph_main_forms_v1') return { data: c.forms, error: null };
      if (name === 'd10_naob_card_binding_v1') return { data: [], error: null };
      if (name === 'd10_lexin_cache_get_v1') return { data: answer, error: null };
      if (name === 'd10_basis_read_v1') return { data: { rows: c.articles.map((a: any) => ({ dictionary_code: 'bm', article_id: a.id ?? a.article_id })) }, error: null };
      if (['d10_record_lexin_r9_review_v1', 'd10_clear_lexin_r9_review_v1', 'd10_card_main_sense_pin_v1'].includes(name)) {
        events.push({ rpc: name, args }); return { data: true, error: null };
      }
      throw new Error(`Unhandled RPC ${name}`);
    },
    from(table: string) {
      assert.ok(table in tables, `Unexpected table ${table}`);
      let op = 'select', row: any, conflict = '', columns = '', single = false, limit = Infinity;
      const filters: ((r: any) => boolean)[] = [];
      const q: any = {
        select(s: string) { columns = s; return q; },
        eq(k: string, v: any) { filters.push(r => r[k] === v); return q; },
        neq(k: string, v: any) { filters.push(r => r[k] !== v); return q; },
        is(k: string, v: any) { filters.push(r => (r[k] ?? null) === v); return q; },
        not(k: string, _op: string, v: any) { filters.push(r => (r[k] ?? null) !== v); return q; },
        in(k: string, vs: any[]) { filters.push(r => vs.includes(r[k])); return q; },
        limit(n: number) { limit = n; return q; },
        maybeSingle() { single = true; return q; },
        upsert(r: any, opts: any) { op = 'upsert'; row = r; conflict = opts.onConflict; return q; },
        delete() { op = 'delete'; return q; },
        async then(resolve: any, reject: any) {
          try {
            if (op === 'select' && table === 'entity_examples' && columns.includes('translation_uk') && failPrevious) {
              return resolve({ data: null, error: { message: 'temporary read failure' } });
            }
            if (op === 'upsert') {
              events.push({ table, op });
              if (table === failTable) return resolve({ data: null, error: { message: 'injected write failure' } });
              const old = tables[table].find(r => conflict.split(',').every(k => (r[k] ?? null) === (row[k] ?? null)));
              if (old) Object.assign(old, structuredClone(row));
              else tables[table].push({ id: `new-${events.length}`, ...structuredClone(row) });
            }
            if (op === 'delete') { events.push({ table, op }); tables[table] = tables[table].filter(r => !filters.every(f => f(r))); }
            const selected = tables[table].filter(r => filters.every(f => f(r)));
            resolve({ data: single ? selected[0] ?? null : structuredClone(selected.slice(0, limit)), count: selected.length, error: null });
          } catch (e) { reject(e); }
        },
      };
      return q;
    },
  };
  return { tables, events, cards, nodes,
    failPrevious() { failPrevious = true; }, failWrite(t: string) { failTable = t; }, setAnswer(a: any) { answer = a; },
    async run(key: string) {
      (globalThis as any).__fakeSupabase = client;
      const response = await handler(new Request('https://test.invalid', { method: 'POST', body: JSON.stringify({
        lemma, lexeme_id: `card-${key}`, dry_run: false, fresh_since: '2026-12-11T00:00:00Z',
      }) }));
      return { status: response.status, body: await response.json() };
    },
  };
}

test('handler transfers styr 12600, preserves another Lexin entry and the AI example, and repeats safely', async () => {
  const f = fixture('styr', true);
  f.tables.entity_translations.push({ id: 'wrong', lexeme_id: 'card--', language_code: 'uk', translation_type: 'primary',
    source: 'lexin', source_entry_id: 12600, translation: 'управління' });
  const ai = { id: 'ai', lexeme_id: 'card--', source: 'ai_fallback', language_code: 'nb', example_text: 'ståk og styr', translation_uk: 'галас і метушня' };
  f.tables.entity_examples.push(structuredClone(ai));
  for (let n = 0; n < 2; n++) {
    const a = await f.run('-'), b = await f.run('II');
    assert.equal(a.body.ok, true, JSON.stringify(a)); assert.equal(b.body.ok, true, JSON.stringify(b));
    assert.ok(!f.tables.entity_translations.some(r => r.lexeme_id === 'card--' && r.source_entry_id === 12600));
    assert.ok(f.tables.entity_translations.some(r => r.lexeme_id === 'card--' && r.source_entry_id === 99001));
    assert.ok(f.tables.entity_translations.some(r => r.lexeme_id === 'card-II' && r.source_entry_id === 12600));
    assert.deepEqual(f.tables.entity_examples.find(r => r.id === 'ai'), ai);
  }
});

test('handler retains an ambiguous stille entry and records R9 without copying it', async () => {
  const f = fixture('stille');
  const old = { id: 'held', lexeme_id: 'card--', source: 'lexin', source_entry_id: 4602, translation: 'висунути', language_code: 'uk', translation_type: 'primary' };
  f.tables.entity_translations.push(structuredClone(old));
  for (const key of ['-', 'IV']) { const r = await f.run(key); assert.equal(r.body.ok, true, JSON.stringify(r)); }
  assert.deepEqual(f.tables.entity_translations.find(r => r.id === 'held'), old);
  assert.ok(!f.tables.entity_translations.some(r => r.lexeme_id === 'card-IV' && r.source_entry_id === 4602));
  assert.ok(f.events.some(e => e.args?.p_reason === 'lexin_r9_sense_ambiguous'));
});

test('a failed write prevents cleanup of every content table', async () => {
  const f = fixture('styr', true);
  f.tables.entity_translations.push({ id: 'old', lexeme_id: 'card--', source: 'lexin', source_entry_id: 12600, translation: 'управління' });
  f.failWrite('entity_definitions');
  const r = await f.run('-');
  assert.equal(r.body.ok, false);
  assert.ok(f.tables.entity_translations.some(r => r.id === 'old'));
  assert.ok(!f.events.some(e => e.op === 'delete'));
});

test('failed reading of previous example translations must not overwrite them or publish other card content', async () => {
  const f = fixture('styr');
  const sentence = 'Hun har styr på økonomien.';
  f.nodes.push({ id: 12600, type: 'E-eks', text: sentence, sub_id: 9999 });
  const old = { id: 'translated', lexeme_id: 'card-II', language_code: 'nb', source: 'lexin', example_text: sentence,
    translation_uk: 'Збережений переклад прикладу', enrichment_evidence: { ai_translation: { version: LEXIN_AI_TRANSLATION_VERSION } } };
  f.tables.entity_examples.push(structuredClone(old));
  f.failPrevious();
  const r = await f.run('II');
  assert.equal(r.status, 503, JSON.stringify(r));
  assert.equal(r.body.error, 'SOURCE_CHECK_INCOMPLETE');
  assert.deepEqual(f.tables.entity_examples.find(r => r.id === 'translated'), old);
  assert.ok(!f.events.some(e => e.op === 'upsert' || e.op === 'delete'));
});

test('successful reading carries the existing AI translation of an unchanged source sentence', async () => {
  const f = fixture('styr');
  const sentence = 'Hun har styr på økonomien.';
  f.nodes.push({ id: 12600, type: 'E-eks', text: sentence, sub_id: 9999 });
  f.tables.entity_examples.push({ id: 'translated', lexeme_id: 'card-II', language_code: 'nb', source: 'lexin',
    example_text: sentence, translation_uk: 'Вона контролює фінанси.',
    enrichment_evidence: { ai_translation: { version: LEXIN_AI_TRANSLATION_VERSION } } });
  const r = await f.run('II');
  assert.equal(r.body.ok, true, JSON.stringify(r));
  assert.equal(f.tables.entity_examples.find(r => r.id === 'translated').translation_uk, 'Вона контролює фінанси.');
  assert.equal(r.body.results.entity_examples.carried_ai_translations, 1);
});

test('successful empty previous-example read permits publication of a source example', async () => {
  const f = fixture('styr');
  f.nodes.push({ id: 12600, type: 'E-eks', text: 'Hun har styr på økonomien.', sub_id: 9999 });
  const r = await f.run('II');
  assert.equal(r.body.ok, true, JSON.stringify(r));
  assert.equal(r.body.results.entity_examples.upserted, 1);
});
