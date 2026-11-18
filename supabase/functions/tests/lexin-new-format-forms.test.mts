// C-1117-14: a new-format Lexin entry (N-lem / N-kat / N-mor) has its inflection read, so a homograph card can take it.
// node --experimental-strip-types --test supabase/functions/tests/lexin-new-format-forms.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { headwordEntries, lexinNodes } from '../_shared/d10-lexin-ru.ts';
import { cardFormWords, parseLexinMorphology, lexinEntryFitsCard } from '../_shared/d10-lexin-homograph-forms.ts';

// the shape of a real response (lexin_legge_merke_til_no.json: entry "sanse", new format; its "(el sansa)" variants are
// left out here; "el" itself is covered by the last test, C-1117-16)
const nodes = lexinNodes({ result: [[
  { id: 7, type: 'N-lem', text: 'sanse' },
  { id: 7, type: 'N-kat', text: 'verb' },
  { id: 7, type: 'N-mor', text: 'sanser sanset sanset' },
  { id: 8, type: 'E-lem', text: 'sanse' },
  { id: 8, type: 'E-kat', text: 'verb' },
  { id: 8, type: 'E-mor', text: 'sanser sanste sanst' },
]] });

test('the N-mor inflection is read like E-mor', () => {
  const forms = parseLexinMorphology('sanser sanset sanset');
  assert.ok(forms.includes('sanset'));
});
test('a homograph card takes the new-format entry whose N-mor fits its forms, and not the other one', () => {
  const card = cardFormWords(['sanse', 'sanser', 'sanset']);
  assert.deepEqual(headwordEntries(nodes, 'sanse', 'verb', { cardForms: card }).map((e) => e.id), [7]);
  const other = cardFormWords(['sanser', 'sanste', 'sanst']);
  assert.deepEqual(headwordEntries(nodes, 'sanse', 'verb', { cardForms: other }).map((e) => e.id), [8]);
  assert.equal(lexinEntryFitsCard([], card), false);   // an entry without inflection is still not taken
});

// C-1117-16: "el" joins variant forms and is not a form itself
test('variant forms "(el merka)": the entry fits the card of merke', () => {
  const forms = parseLexinMorphology('merker merket (el merka) merket (el merka)');
  assert.deepEqual(forms, ['merka', 'merker', 'merket']);
  assert.equal(lexinEntryFitsCard(forms, cardFormWords(['merke', 'merker', 'merket', 'merka'])), true);
});
