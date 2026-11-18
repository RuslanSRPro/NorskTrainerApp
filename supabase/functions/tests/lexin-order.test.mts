// C-1117-18: Lexin senses follow Lexin's own order (resArray: pol-1, pol-2 ...), whatever order the nodes come in.
// node --experimental-strip-types --test supabase/functions/tests/lexin-order.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseLexinSenses } from '../_shared/source-senses.ts';

const load = (name: string) => JSON.parse(readFileSync(new URL(`./fixtures/lexin_eng/${name}`, import.meta.url), 'utf8'));

test('ta: the same senses in the same order from two answers whose nodes come in different orders', () => {
  const a = parseLexinSenses(load('ta_eng0.json'), 'ta').filter((s) => s.kind === 'entry').map((s) => s.entry_id);
  const b = parseLexinSenses(load('ta_eng1.json'), 'ta').filter((s) => s.kind === 'entry').map((s) => s.entry_id);
  assert.deepEqual(a, b);
  assert.deepEqual(a.slice(0, 3), ['4845', '4846', '4847']);   // the first three of resArray
});
test('vare: Lexin order kept (5356 before 5357)', () => {
  const ids = parseLexinSenses(load('vare_eng0.json'), 'vare').filter((s) => s.kind === 'entry').map((s) => s.entry_id);
  assert.ok(ids.indexOf('5356') < ids.indexOf('5357'));
});
