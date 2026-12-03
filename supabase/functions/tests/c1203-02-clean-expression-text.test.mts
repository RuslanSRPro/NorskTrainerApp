// C-1203-02 (B): a stray space in the text of an expression («gripe til », «gi  noen kurven») is cleaned where Ordbøkene's lemma
// is read, where a candidate is promoted, and in the database before every write (trigger a0_d10_expression_text_clean_v1).
// node --experimental-transform-types --test supabase/functions/tests/c1203-02-clean-expression-text.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { cleanExpressionText as clean } from '../_shared/clean-expression-text.ts';

const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');

test('cleanExpressionText: edges, double and no-break spaces; non-text and empty give null', () => {
  assert.equal(clean('gripe til '), 'gripe til');
  assert.equal(clean(' stenge av '), 'stenge av');
  assert.equal(clean('gi  noen kurven'), 'gi noen kurven');
  assert.equal(clean('som å skvette  vann på gåsa'), 'som å skvette vann på gåsa');
  assert.equal(clean('holde til gode (med)'), 'holde til gode (med)');
  assert.equal(clean('   '), null);
  assert.equal(clean(null), null);
  assert.equal(clean(undefined), null);
  assert.equal(clean(5), null);
});
test('the extractor cleans the sub-article lemma before the candidate is saved; the promotion cleans the candidate lemma', () => {
  const ext = read('../ordbokene-expression-extractor/index.ts');
  assert.match(ext, /import \{ cleanExpressionText \} from '\.\.\/_shared\/clean-expression-text\.ts';/);
  assert.match(ext, /const lemma = cleanExpressionText\(getSubArticleLemma\(sub\)\);/);
  const pro = read('../ordbokene-expression-promotion-worker/index.ts');
  assert.match(pro, /import \{ cleanExpressionText \} from '\.\.\/_shared\/clean-expression-text\.ts';/);
  assert.match(pro, /candidate\.lemma = cleanExpressionText\(candidate\.lemma\) \?\? candidate\.lemma;/);
});
test('SQL: the cleaning trigger comes first among the BEFORE triggers (name order) and leaves the key alone', () => {
  const sql = read('../../migrations/20261203100000_d10_c1203_02_expression_text_clean_v1.sql');
  assert.match(sql, /CREATE TRIGGER a0_d10_expression_text_clean_v1\s+BEFORE INSERT OR UPDATE OF lemma, display_form ON public\.expression_catalog/);
  // the other BEFORE triggers of the table (916, 03.12.2026) all sort after it
  for (const other of ['d10_expr_category_before_insert_v1', 'expression_catalog_frequency_cefr_trigger',
    'trg_d10_expression_identity_key_v1', 'trg_expression_catalog_before_write', 'trg_expression_catalog_recompute_review_status']) {
    assert.ok('a0_d10_expression_text_clean_v1' < other, other);
  }
  assert.doesNotMatch(sql, /NEW\.normalized_key/);
  assert.match(sql, /chr\(160\)/);
  assert.match(sql, /C120302_TRIGGER_PROBE_FAILED/);
});
test('SQL: the one-time cleanup is all-or-nothing and checks ids, keys, lexeme links', () => {
  const sql = readFileSync(new URL('../../pending/c1203_02_clean_rows_v1.sql', import.meta.url), 'utf8').replace(/\r\n/g, '\n');
  for (const w of ['C120302_UNEXPECTED_ROW_COUNT', 'C120302_CLEANUP_CHECK_FAILED', 'normalized_key IS DISTINCT FROM', 'lexeme_id IS DISTINCT FROM'])
    assert.ok(sql.includes(w), w);
});
