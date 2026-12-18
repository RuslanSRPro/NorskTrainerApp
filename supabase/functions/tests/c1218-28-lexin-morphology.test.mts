// C-1218-28 (D124-a2.2 step 1): the Lexin worker stores the entry's part of speech and, for a noun, its gender with the
// inflection text it was read from; the gender comes from the article or the definite singular only (lexin-morphology.ts).
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
// The handler fixture is the one of c1211-03-lexin-handler (same mock client, same sample answers of Lexin).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { lexinGender } from '../_shared/lexin-morphology.ts';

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

test('gender: from the article, else from the definite singular; nothing is guessed', () => {
  const g = (t: string, l: string) => { const r = lexinGender(t, l); return `${r.gender}:${r.basis}`; };
  assert.equal(g('en (ei) vise visen (visa) viser visene', 'vise'), 'm/f:article');
  assert.equal(g('et lys lyset lys lysene (lysa)', 'lys'), 'n:article');
  assert.equal(g('en brus brusen brus brusene', 'brus'), 'm:article');
  assert.equal(g('kursen kurser kursene', 'kurs'), 'm:definite_form', 'kurs, en: course');
  assert.equal(g('kurset kurs kursa', 'kurs'), 'n:definite_form', 'kurs, et: a class');
  assert.equal(g('-stikken (el -stikka) -stikker -stikkene', 'stikke'), 'm/f:definite_form');
  assert.equal(g('-laget -lag -lagene (el -laga)', 'lag'), 'n:definite_form');
  assert.equal(g('låsen (el låset) låser (el lås) låsene (el låsa)', 'lås'), 'm/n:definite_form');
  assert.equal(g('eksamen eksamenen eksamener eksamenene', 'eksamen'), 'm:definite_form', 'the lemma itself is skipped');
  assert.equal(g('-pengene', 'penger'), 'null:null', 'a plural proves nothing');
  assert.equal(g('søsknene (el søskena)', 'søsken'), 'null:null');
  assert.equal(g('', 'råd'), 'null:null');
});

test('the worker writes part of speech, gender and the inflection text on the rows of the entry', async () => {
  const f = fixture('styr', true);
  const r = await f.run('-');
  assert.equal(r.body.ok, true, JSON.stringify(r));
  const rows = f.tables.entity_translations.filter((t: any) => t.lexeme_id === 'card--' && t.source_entry_id === 99001);
  assert.ok(rows.length >= 1);
  for (const t of rows) {
    assert.equal(t.source_pos, 'noun'); assert.equal(t.source_gender, 'n'); assert.equal(t.source_morphology, 'et styr styret styra styrene');
    assert.equal(t.source_gender_basis, 'article', 'C-1218-29: the basis is stored');
  }
  const verbs = fixture('vinne');
  for (const c of verbs.cards) { const v = await verbs.run(c.key); assert.equal(v.body.ok, true, JSON.stringify(v).slice(0, 300)); }
  const vr = verbs.tables.entity_translations.filter((t: any) => t.source === 'lexin' && t.translation_type === 'primary');
  assert.ok(vr.length > 0, JSON.stringify(verbs.tables.entity_translations.slice(0, 2)));
  assert.ok(vr.length > 0);
  for (const t of vr) { assert.equal(t.source_pos, 'verb'); assert.equal(t.source_gender, null, 'a gender only for nouns'); assert.equal(t.source_gender_basis, null); }
});
