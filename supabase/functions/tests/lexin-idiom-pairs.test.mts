// C-1117-34: Lexin expressions inside an entry are paired with THEIR translations (by sub_id / index), never with the
// first translation of the entry.  node --experimental-strip-types --test supabase/functions/tests/lexin-idiom-pairs.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { pairLexinIdioms } from '../_shared/lexin-idiom-pairs.ts';

function bucket(file: string, id: number) {
  const data = JSON.parse(readFileSync(new URL(`./fixtures/lexin_eng/${file}`, import.meta.url), 'utf8'));
  const out: any[] = [];
  const walk = (x: any) => { if (Array.isArray(x)) x.forEach(walk); else if (x && typeof x === 'object') {
    if (typeof x.type === 'string' && 'text' in x && Number(x.id) === id) out.push(x); Object.values(x).forEach(walk); } };
  walk(data.result ?? data);
  return out;
}
const head = (s: any) => String(s?.text ?? '').split('(')[0].trim();

test('ta (4845): each expression gets its own Ukrainian and English translation', () => {
  const pairs = pairLexinIdioms(bucket('ta_eng1.json', 4845));
  const byIdiom = new Map(pairs.map((p) => [head(p.idiom), [head(p.uk), head(p.en)]]));
  assert.deepEqual(byIdiom.get('ta del i'), ['брати участь', 'participate']);
  assert.deepEqual(byIdiom.get('i det hele tatt'), ['зовсім, загалом', 'on the whole']);
  assert.deepEqual(byIdiom.get('ta det som det kommer'), ['вирішувати на ходу, діяти за ситуацією', 'take things as they come']);
  // «study» (sub 301) stands before the first expression: it belongs to none of them
  assert.equal(pairs.some((p) => head(p.en) === 'study'), false);
});

test('vare (5356): two senses of «ta vare på» keep their own translations, whatever the node order', () => {
  const nodes = bucket('vare_eng1.json', 5356);
  for (const order of [nodes, [...nodes].reverse()]) {
    const pairs = pairLexinIdioms(order);
    assert.deepEqual(pairs.map((p) => [head(p.idiom), head(p.uk), head(p.en)]), [
      ['ta vare på', 'піклуватися про', 'take care of'],
      ['ta vare på', 'зберігати', 'keep'],
      ['ta seg i vare', 'бути обережним', 'be careful, watch one\'s step']]);
  }
});

test('an expression without its own translation gets none (not the first one of the entry)', () => {
  const pairs = pairLexinIdioms([
    { type: 'B-idi', sub_id: 95, text: 'be conspicuous by one\'s absence' },
    { type: 'E-idi', sub_id: 93, text: 'lyse med sitt fravær (være påfallende fraværende)' },
    { type: 'E-idi', sub_id: 120, text: 'lyse opp' },
    { type: 'Ukr-idi', sub_id: 130, index: 0, text: 'впадати в око своєю відсутністю' }]);
  const opp = pairs.find((p) => head(p.idiom) === 'lyse opp')!;
  assert.equal(opp.en, null);
  assert.equal(opp.uk, null);
  assert.equal(head(pairs[0].en), 'be conspicuous by one\'s absence');
});
