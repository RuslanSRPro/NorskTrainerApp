// C-1203-04: of two expression cards that differ only by a leading en/ei/et, the card WITH the article stays.
// node --experimental-transform-types --test supabase/functions/tests/c1203-04-article-card-identity.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const sql = read('../../migrations/20261203140000_d10_c1203_04_article_card_identity_v1.sql');
const hide = read('../../pending/c1203_04_hide_article_twins_v1.sql');

test('both live functions are patched in one block with the exact live anchors', () => {
  assert.ok(sql.includes("$a$      RETURN jsonb_build_object('ok', false, 'reason', 'expression_identity_differs');$a$"));
  assert.ok(sql.includes("$a$ IF key_a<>key_c THEN RETURN jsonb_build_object('ok',false,'action','needs_manual_review','reason','whole_unit_identity_mismatch');END IF;$a$"));
  assert.ok(sql.includes("position('C-1203-04' in d) > 0"));
});

test('only the direction "hide without article, keep with article"; base of two words; kept card has a catalog row', () => {
  assert.match(sql, /IF km ~ '\^\(en\|ei\|et\) ' AND regexp_replace\(km, '\^\(en\|ei\|et\) ', ''\) = ka AND ka LIKE '% %'/);
  assert.match(sql, /e\.lexeme_id = m\.id/);
  assert.match(sql, /key_c ~ '\^\(en\|ei\|et\) ' AND regexp_replace\(key_c,'\^\(en\|ei\|et\) ',''\)=key_a/);
  assert.match(sql, /C120304_PROBE_FAILED reverse direction accepted/);
});

test('the migration hides nothing; the merge goes through the standard function and skips unproven pairs', () => {
  assert.doesNotMatch(sql, /d10_hide_confirmed_duplicate_v1\(p\.|UPDATE public\.lexemes|DELETE FROM/i);
  assert.match(hide, /public\.d10_hide_confirmed_duplicate_v1\(p\.hide_id, p\.keep_id\)/);
  assert.match(hide, /'skipped'/);
  assert.match(hide, /C120304_UNEXPECTED_PAIR_COUNT/);
});

test('04b: the kept card own catalog row may store the key without the article (query 938)', () => {
  const b = read('../../migrations/20261203150000_d10_c1203_04b_article_catalog_key_v1.sql');
  assert.ok(b.includes("$a$valid:=EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id=v AND e.normalized_key=key_c);$a$"));
  assert.match(b, /e\.lexeme_id=v AND \(e\.normalized_key=key_c/);
  assert.match(b, /C120304B_NEEDS_935_FIRST/);
  assert.doesNotMatch(b, /d10_hide_confirmed_duplicate_v1\(p\.|UPDATE public\.lexemes|DELETE FROM/i);
});
