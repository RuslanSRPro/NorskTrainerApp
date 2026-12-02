// C-1201-18 (decided 02.12.2026): family 360 of an adjective, as for verbs and nouns - roots of the job, member check,
// NAOB articles "adjektiv" (every «uttrykk», forms filter for referenced articles as for a noun), icon in the app.
// SQL patches checked on local PostgreSQL 16 against the live texts of 25.11 (all four or none).
// node --experimental-transform-types --test supabase/functions/tests/c1201-18-adjective-family.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');

test('SQL: the four live functions take adjective roots; verbs and nouns unchanged; one block', () => {
  const sql = read('../../migrations/20261202230000_d10_c1201_18_adjective_family_v1.sql');
  assert.match(sql, /RETURN p_root_pos IN \('verb', 'noun', 'adjective'\);/);
  assert.equal((sql.match(/l\.pos IN \('verb', 'noun', 'adjective'\)/g) ?? []).length, 3);
  assert.match(sql, /IF v_pos IN \('noun', 'adjective'\) THEN/);
  assert.match(sql, /WHERE \(v_pos IN \('noun', 'adjective'\) OR g\.raw LIKE v_lemma \|\| ' %'\)/);
  assert.match(sql, /DO \$do\$ BEGIN[\s\S]*END \$do\$;/);
});

test('NAOB worker: an adjective root takes the articles "adjektiv"', () => {
  const w = read('../naob-family-expressions-worker/index.ts');
  assert.match(w, /rootCard\?\.pos === 'adjective' \? 'adjective' : 'verb'/);
  assert.match(w, /rootPos === 'adjective' \? 'adjektiv'/);
});

test('app: the 360 icon is shown for an adjective', () => {
  const app = read('../../../components/Lexeme360.tsx');
  assert.match(app, /value === 'adjective'/);
});
