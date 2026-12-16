// C-1216-18 (D114) against the REAL SQL: which accepted AI examples made for another variant of the same Lexin sense are shown.
// Needs a local database: C121618_PG_DB=<db> (psql as postgres; its tables are reset); skipped otherwise.
// Run: C121618_PG_DB=c18 node --experimental-transform-types --test supabase/functions/tests/c1216-18-example-sense-pg.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
const DB = process.env.C121618_PG_DB; const skip = !DB ? 'C121618_PG_DB not set (needs a local PostgreSQL)' : false;
const sql = readFileSync(new URL('../../migrations/20261217120000_d10_c1216_19_example_same_sense.sql', import.meta.url), 'utf8').replace(/\r/g, '');
const fn = (name: string) => { const i = sql.indexOf(`CREATE FUNCTION private.${name}`); return sql.slice(i, sql.indexOf('$fn$;', i) + 5); };
const psql = (s: string) => execFileSync('sudo', ['-u', 'postgres', 'psql', '-d', DB!, '-Atq', '-v', 'ON_ERROR_STOP=1'], { input: s, encoding: 'utf8' }).trim();
const q = (v: unknown) => `'${String(typeof v === 'object' ? JSON.stringify(v) : v).replaceAll("'", "''")}'`;
const CARD = '00000000-0000-0000-0000-000000000001', B = '00000000-0000-0000-0000-0000000000b1';
function shown(o: { value: string; variants?: string[]; approved: string; hl: unknown; pos?: string; status?: string; nb?: string; uk?: string; otherSense?: string[] }): boolean {
  const answer = { translation_ua: [o.approved], example_nb: 'nb', example_translation_ua: 'uk', example_highlights_uk: o.hl };
  const ev = { review: { status: o.status ?? 'accepted', approved_proposal: { context: { pos: o.pos ?? 'verb' }, answer } } };
  const rows = [`(${q(B)},${q(CARD)},${q(o.value)},1)`, ...(o.variants ?? []).map((v) => `(gen_random_uuid(),${q(CARD)},${q(v)},1)`), ...(o.otherSense ?? []).map((v) => `(gen_random_uuid(),${q(CARD)},${q(v)},2)`)];
  return psql(`TRUNCATE public.entity_translations; INSERT INTO public.entity_translations(id,lexeme_id,translation,sense_rank) VALUES ${rows.join(',')};
SELECT private.d10_example_same_lexin_sense_v1(${q(CARD)},${q(B)},${q(o.value)},${q(o.nb ?? 'nb')},${q(o.uk ?? 'uk')},${q(ev)}::jsonb);`).split('\n').at(-1) === 't';
}
test('setup', { skip }, () => { psql(`DROP SCHEMA IF EXISTS private CASCADE; CREATE SCHEMA private; DROP TABLE IF EXISTS public.entity_translations, public.lexemes CASCADE;
CREATE TABLE public.lexemes(id uuid, pos text); INSERT INTO public.lexemes VALUES (${q(CARD)},'verb');
CREATE TABLE public.entity_translations(id uuid, lexeme_id uuid, expression_id uuid, source text DEFAULT 'lexin', language_code text DEFAULT 'uk', translation_type text DEFAULT 'primary',
 source_entry_id bigint DEFAULT 1, sense_rank int, translation text, canonical_translation text);
${fn('d10_uk_stem_v1')}
${fn('d10_example_same_lexin_sense_v1')}`); });
test('a form or the aspect partner of the shown translation', { skip }, () => {
  assert.ok(shown({ value: 'існувати', variants: ['проіснувати'], approved: 'проіснувати', hl: ['існує'] }));
  assert.ok(shown({ value: 'питати', variants: ['запитати', 'запитуватися'], approved: 'запитуватися', hl: ['запитала'] }));
  assert.ok(shown({ value: 'ділити', variants: ['розділяти', 'розділити'], approved: 'розділяти', hl: ['розділила'] }));
  assert.ok(shown({ value: 'указувати', variants: ['вказувати'], approved: 'вказувати', hl: ['вказують'] }));
});
test('a synonym, another sense, another part of speech, a changed sentence, no highlight or a short stem stay hidden', { skip }, () => {
  assert.ok(!shown({ value: 'гасити', variants: ['вимикати', 'затамовувати'], approved: 'затамовувати', hl: ['вимикає'] }), 'slukke');
  assert.ok(!shown({ value: 'вірити', variants: ['повірити'], approved: 'повірити', hl: ['думаю'] }), 'tro');
  assert.ok(!shown({ value: 'вірити', variants: ['повірити'], approved: 'повірити', hl: ['перевірили'] }), 'another verb with the same root');
  assert.ok(!shown({ value: 'різкий', otherSense: ['гарячкуватий'], approved: 'гарячкуватий', hl: ['різкий'] }), 'approved for another sense');
  const good = { value: 'існувати', variants: ['проіснувати'], approved: 'проіснувати', hl: ['існує'] };
  assert.ok(!shown({ ...good, pos: 'noun' })); assert.ok(!shown({ ...good, nb: 'another' })); assert.ok(!shown({ ...good, uk: 'another' }));
  assert.ok(!shown({ ...good, status: 'rejected' })); assert.ok(!shown({ ...good, hl: null })); assert.ok(!shown({ ...good, hl: [] }));
  assert.ok(!shown({ value: 'лити', variants: ['налити'], approved: 'налити', hl: ['налити'] }), 'a stem of two letters proves nothing');
});

test('C-1216-19: the migration and its rollback work pasted with Windows line ends, and with Unix ones', { skip }, () => {
  const back = readFileSync(new URL('../../../scripts/d10/C-1216-19_rollback.sql', import.meta.url), 'utf8').replace(/\r/g, '');
  const body = `
  SELECT CASE WHEN basis.value IS NULL THEN 'x'
             AND e.enrichment_evidence #>> ARRAY['a',
                   CASE basis.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END,'0'] = basis.value THEN 'own'
        ELSE 'unknown' END;
`.replace("THEN 'x'\n             AND", "THEN 'x'\n        WHEN true AND");
  const state = () => psql(`SELECT md5(replace(prosrc, E'\\r', '')) FROM pg_proc WHERE proname = 'd10_card_example_candidates_v1'`);
  for (const eol of ['\r\n', '\n']) {
    psql(`SET check_function_bodies = off; DROP SCHEMA private CASCADE; CREATE SCHEMA private; CREATE FUNCTION private.d10_card_example_candidates_v1(uuid[]) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path TO '' AS $f$${body}$f$;`);
    const before = state();
    const run = (s: string) => psql('SET check_function_bodies = off;\n' + s.replace('0cf066bd299fc216d65fe72632b2b387', before).replaceAll('\n', eol));
    run(sql); assert.notEqual(state(), before);
    assert.equal(psql(`SELECT count(*) FROM pg_proc WHERE proname = 'd10_card_example_candidates_v1' AND prosrc LIKE '%d10_example_same_lexin_sense_v1(scoped.id%'`), '1');
    run(back); assert.equal(state(), before);
  }
});
