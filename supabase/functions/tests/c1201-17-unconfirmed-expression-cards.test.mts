// C-1201-17 (decided 02.12.2026): an old expression card a fresh analysis did not confirm is out of TRAINING only
// (is_learning_lexeme = false + reason), still active and found by search (grey); it returns to training when a later
// analysis confirms the whole unit (the promotion's bind step). SQL checked on local PostgreSQL 16.
// node --experimental-transform-types --test supabase/functions/tests/c1201-17-unconfirmed-expression-cards.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const sql = read('../../migrations/20261202210000_d10_c1201_17_unconfirmed_expression_cards_v1.sql');

test('only out of training: dictionary_status is never set, the reason marks the card', () => {
  assert.ok(!/dictionary_status = 'excluded'/.test(sql));
  assert.match(sql, /UPDATE public\.lexemes l SET is_learning_lexeme = false,\s+dictionary_exclusion_reason = 'c1201_17_expression_not_confirmed'/);
  assert.match(sql, /WHERE t\.id = l\.id AND t\.adm = 'NO_CONFIRMED_WHOLE_UNIT_REGISTRATION'/);
  assert.match(sql, /INSERT INTO private\.d10_c120117_backup_v1\(key, payload\)\s+SELECT 'hidden:' \|\| l\.id, to_jsonb\(l\)/);
});

test('the bind step returns the card to training before it binds (confirmed whole unit only)', () => {
  const restore = sql.indexOf("UPDATE public.lexemes l SET dictionary_exclusion_reason = NULL,");
  const bind = sql.indexOf('v_id := public.upsert_expression_catalog(');
  assert.ok(restore > 0 && bind > restore);
  assert.match(sql.slice(0, restore), /sc\.registered_entry = true AND sc\.evidence ->> 'original_quality' IN \('registered_entry', 'structured_entry_match'\)/);
});

test('search finds such a card when nothing trainable matches', () => {
  const api = read('../../../services/api.ts');
  assert.match(api, /export const UNCONFIRMED_EXPRESSION_REASON = 'c1201_17_expression_not_confirmed';/);
  assert.match(api, /\.eq\('dictionary_exclusion_reason', UNCONFIRMED_EXPRESSION_REASON\)/);
});

test('C-1201-17b: the return to training never revives a duplicate (the expression already has a card)', () => {
  const guard = read('../../migrations/20261202220000_d10_c1201_17b_restore_guard_v1.sql');
  const restore = guard.indexOf('UPDATE public.lexemes l SET dictionary_exclusion_reason = NULL,');
  const before = guard.slice(0, restore);
  assert.match(before, /NOT EXISTS \(SELECT 1 FROM public\.expression_catalog e\s+WHERE e\.lexeme_id IS NOT NULL AND e\.lexeme_id <> l\.id/);
  assert.match(before, /NOT EXISTS \(SELECT 1 FROM public\.lexemes o\s+WHERE o\.id <> l\.id AND o\.pos = 'expression'/);
});
