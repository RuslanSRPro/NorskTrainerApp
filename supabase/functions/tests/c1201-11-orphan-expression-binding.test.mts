// C-1201-11 (decided 02.12.2026): a dictionary-confirmed expression item without a catalog row takes the expression
// branch of the promotion (was: a WORD card of part of speech "expression", no enrichment - "holde seg inne")
// node --experimental-transform-types --test supabase/functions/tests/c1201-11-orphan-expression-binding.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const sql = readFileSync(new URL('../../migrations/20261202170000_d10_c1201_11_orphan_expression_binding_v1.sql', import.meta.url), 'utf8')
  .replace(/\r\n/g, '\n');
const fn = sql.slice(sql.indexOf('CREATE OR REPLACE FUNCTION private.d10_bind_orphan_expression_items_v1'), sql.indexOf('DO $do$'));

test('only expression items of the page without a catalog row, still in source checks', () => {
  assert.match(fn, /i\.match_type = 'expression' AND i\.expression_id IS NULL AND i\.current_stage = 'source_checks'/);
  assert.match(fn, /i\.id = ANY \(coalesce\(p_item_ids, '\{\}'::uuid\[\]\)\)/);
});

test('only whole-unit confirmation (rank 4-5) binds; usage examples (rank 3) never do', () => {
  assert.match(fn, /sc\.registered_entry = true AND sc\.evidence ->> 'original_quality' IN \('registered_entry', 'structured_entry_match'\)/);
  assert.match(fn, /sc\.whole_unit_match = true AND sc\.evidence ->> 'original_quality' = 'structured_entry_match'/);
  assert.doesNotMatch(fn, /usage_example_match|learner_dictionary|usage_match/);
});

test('the catalog row is made by the existing upsert; an existing word card of the expression is reused', () => {
  assert.match(fn, /v_id := public\.upsert_expression_catalog\(p_lemma => r\.lemma/);
  assert.match(fn, /public\.d10_expression_lemma_identity_v1\(l\.lemma\) = public\.d10_expression_lemma_identity_v1\(r\.lemma\)/);
  assert.match(fn, /UPDATE public\.expression_catalog SET lexeme_id = v_card WHERE id = v_id AND lexeme_id IS NULL/);
});

test('the promotion calls the binding before its branches; anchored patch, exactly one match', () => {
  assert.match(sql, /PERFORM private\.d10_bind_orphan_expression_items_v1\(p_job_id, v_item_ids\);\$r\$;/);
  assert.match(sql, /IF v_n <> 1 THEN RAISE EXCEPTION 'C120111_PROMOTION_ANCHOR_MATCHES_%', v_n;/);
});
