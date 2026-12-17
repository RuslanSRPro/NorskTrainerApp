// C-1218-03: the migration of the four display functions and its rollback, pasted with Windows and Unix line ends, in both directions.
// What the functions then show was checked on the real ones in a rolled-back block (17.12.2026). Needs C121618_PG_DB=<local db>.
// Run: C121618_PG_DB=c18 node --experimental-transform-types --test supabase/functions/tests/c1218-03-display-pg.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
const DB = process.env.C121618_PG_DB; const skip = !DB ? 'C121618_PG_DB not set (needs a local PostgreSQL)' : false;
const file = (p: string) => readFileSync(new URL('../../../' + p, import.meta.url), 'utf8').replace(/\r/g, '');
const psql = (s: string) => execFileSync('sudo', ['-u', 'postgres', 'psql', '-d', DB!, '-Atq', '-v', 'ON_ERROR_STOP=1'], { input: 'SET check_function_bodies = off;\n' + s, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim();
const F = { 'private.d10_card_example_candidates_v1(uuid[])': `SELECT CASE WHEN true THEN 1\n        -- Evidence about the source sentence alone never approves a translation.\n  WHEN false THEN 2 END;`,
  'private.d10_canonical_examples_v2(uuid[])': `SELECT 1\n  ORDER BY c.lexeme_id, c.display_priority, x;`,
  'public.get_lexeme360_examples_v1(uuid[],uuid[])': `SELECT\n      CASE WHEN c.translated AND c.basis_value IS NOT NULL AND position('a' in b) > 0 THEN 0 ELSE 1 END AS rnd;`,
  'private.d10_problem_cards_chunk_v3(uuid[])': `WITH learning AS (SELECT 1),\n ex AS MATERIALIZED (\n SELECT q.card_id,\n   bool_or(coalesce(q.translation_uk,'') ~ '[[:alpha:]]') any_uk\n FROM (\n   SELECT e.lexeme_id card_id, e.example_text, e.translation_uk\n   UNION ALL\n   SELECT x.lexeme_id, e.example_text, e.translation_uk) q)\n SELECT 1;` } as Record<string, string>;
const state = () => psql(`SELECT string_agg(md5(replace(prosrc, E'\\r', '')), ',' ORDER BY f) FROM unnest(ARRAY['${Object.keys(F).join("','")}']) f JOIN pg_proc p ON p.oid = f::regprocedure`);
const md5 = (name: string) => psql(`SELECT md5(replace(prosrc, E'\\r', '')) FROM pg_proc WHERE oid = '${name}'::regprocedure`);
test('migration, rollback, migration again; another body is refused and nothing is changed', { skip }, () => {
  for (const eol of ['\r\n', '\n']) {
    psql('DROP SCHEMA IF EXISTS private CASCADE; CREATE SCHEMA private; DROP FUNCTION IF EXISTS public.get_lexeme360_examples_v1(uuid[],uuid[]);' +
      Object.entries(F).map(([n, b]) => `CREATE FUNCTION ${n} RETURNS text LANGUAGE sql STABLE AS $f$\n${b}\n$f$;`.replaceAll('\n', '\r\n')).join('\n'));
    let up = file('supabase/migrations/20261218110000_d10_c1218_03_lexin_pairs_checked.sql'), down = file('scripts/d10/C-1218-03_rollback.sql');
    assert.throws(() => psql(up.replaceAll('\n', eol)), /C1218_03_BASELINE_DIFFERS/);
    for (const n of Object.keys(F)) { const old = new RegExp(`('${n.replace(/[()[\].]/g, '\\$&')}', ')[0-9a-f]{32}`); up = up.replace(old, `$1${md5(n)}`); down = down.replace(old, `$1${md5(n)}`); }
    const before = state(); psql(up.replaceAll('\n', eol)); const after = state(); assert.ok(before.split(',').every((x, i) => x !== after.split(',')[i]), 'all four changed');
    const body = psql(`SELECT prosrc FROM pg_proc WHERE proname = 'd10_problem_cards_chunk_v3'`); assert.match(body, /refused AS MATERIALIZED[\s\S]*refused\.id = q\.id[\s\S]*card_id, e\.id, e\.example_text[\s\S]*x\.lexeme_id, e\.id, e\.example_text/);
    psql(down.replaceAll('\n', eol)); assert.equal(state(), before); psql(up.replaceAll('\n', eol)); assert.equal(state(), after);
  }
});
