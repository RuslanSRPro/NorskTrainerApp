// C-1218-04: when an earlier acceptance of a Lexin pair still counts - one table of cases for the code (no second payment) and for
// the SQL (first place on the card). The PG part needs C121618_PG_DB=<local db>; the rest runs always.
// Run: C121618_PG_DB=c18 node --experimental-transform-types --test supabase/functions/tests/c1218-04-accepted-pair.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { pairAccepted } from '../_shared/lexin-example-order.ts';
import { CONTENT_RULES_VERSION as RULES } from '../ai-enrichment-worker/translation-review-policy.ts';
const DB = process.env.C121618_PG_DB; const skip = !DB ? 'C121618_PG_DB not set (needs a local PostgreSQL)' : false;
const file = (p: string) => readFileSync(new URL('../../../' + p, import.meta.url), 'utf8').replace(/\r/g, '');
const up = file('supabase/migrations/20261218120000_d10_c1218_04_accepted_pair_conditions.sql'), down = file('scripts/d10/C-1218-04_rollback.sql');
const check = { status: 'accepted', rules: RULES, card_translation: 'укусити', card_sense_ref: '7:1', example_nb: 'fisken biter', translation_uk: 'риба клює' };
const now = { nb: 'fisken biter', uk: 'риба клює', value: 'укусити', ref: '7:1' as string | null };
const cases: Array<[string, any, typeof now, boolean]> = [
  ['nothing changed', check, now, true],
  ['spaces at the edges', { ...check, translation_uk: ' риба клює ' }, now, true],
  ['no sense on either side', { ...check, card_sense_ref: null }, { ...now, ref: null }, true],
  ['another sense, the same translation text', check, { ...now, ref: '7:2' }, false],
  ['the sense became known', { ...check, card_sense_ref: null }, now, false],
  ['another Ukrainian sentence', check, { ...now, uk: 'риба кусає' }, false],
  ['another Norwegian sentence', check, { ...now, nb: 'hunden biter' }, false],
  ['another card translation', check, { ...now, value: 'кусати' }, false],
  ['earlier rules', { ...check, rules: 'C-1218-02' }, now, false],
  ['no rules recorded', { ...check, rules: undefined }, now, false],
  ['refused', { ...check, status: 'refused' }, now, false],
  ['never checked', null, now, false],
];
test('the code: an acceptance counts only for exactly what was judged', () => {
  for (const [name, c, n, want] of cases) assert.equal(pairAccepted({ example_text: n.nb, translation_uk: n.uk, enrichment_evidence: c ? { card_sense_check: c } : {} }, { uk: n.value, senseRef: n.ref }, RULES), want, name);
});
test('the version of the rules in the newest migration that sets it is the one of the code', () => {
  assert.equal(up.match(/d10_content_rules_version_v1\(\) RETURNS text[^$]*\$fn\$ SELECT '([^']+)'/)?.[1], RULES, 'a new CONTENT_RULES_VERSION needs a migration of private.d10_content_rules_version_v1');
});
const psql = (s: string) => execFileSync('sudo', ['-u', 'postgres', 'psql', '-d', DB!, '-Atq', '-v', 'ON_ERROR_STOP=1'], { input: 'SET check_function_bodies = off;\n' + s, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim();
const lit = (v: unknown) => v == null ? 'NULL' : `'${String(typeof v === 'object' ? JSON.stringify(v) : v).replaceAll("'", "''")}'`;
test('the SQL decides every case as the code does; migration and rollback with both line ends', { skip }, () => {
  const anchor = up.match(/a text := \$x\$([\s\S]*?)\$x\$/)![1], F = ['private.d10_canonical_examples_v2(uuid[])', 'public.get_lexeme360_examples_v1(uuid[],uuid[])'];
  const state = () => psql(`SELECT string_agg(md5(replace(prosrc, E'\\r', '')), ',' ORDER BY f) FROM unnest(ARRAY['${F.join("','")}']) f JOIN pg_proc p ON p.oid = f::regprocedure`);
  for (const eol of ['\r\n', '\n']) {
    psql(`DROP SCHEMA IF EXISTS private CASCADE; CREATE SCHEMA private; DROP FUNCTION IF EXISTS ${F[1]};` + F.map((n) => `CREATE FUNCTION ${n} RETURNS int LANGUAGE sql AS $f$SELECT CASE WHEN ${anchor} THEN 0 ELSE 1 END$f$;`).join('\n'));
    const before = state(), md = before.split(',')[0]; const set = (s: string) => s.replace(/(_v[12]\(uuid\[\](?:,uuid\[\])?\)', ')[0-9a-f]{32}/g, `$1${md}`).replaceAll('\n', eol);
    assert.throws(() => psql(up.replaceAll('\n', eol)), /C1218_04_BASELINE_DIFFERS/);
    psql(set(up)); assert.notEqual(state(), before);
    for (const [name, c, n, want] of cases) assert.equal(psql(`SELECT private.d10_lexin_pair_accepted_v1('lexin', ${lit(c ? { card_sense_check: c } : {})}::jsonb, ${lit(n.nb)}, ${lit(n.uk)}, ${lit(n.value)}, ${lit(n.ref)})`), want ? 't' : 'f', name);
    assert.equal(psql(`SELECT private.d10_lexin_pair_accepted_v1('ai_fallback', ${lit({ card_sense_check: check })}::jsonb, 'fisken biter', 'риба клює', 'укусити', '7:1'), private.d10_lexin_pair_accepted_v1('lexin', NULL, NULL, NULL, NULL, NULL)`), 'f|f');
    psql(set(down)); assert.equal(state(), before);
  }
});
