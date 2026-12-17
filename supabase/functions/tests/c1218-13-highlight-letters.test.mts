// C-1218-13: a marked word that differs from the sentence by a capital letter only is the word of the sentence.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { sameLetters, tidyHighlightAnswer } from '../ai-enrichment-worker/highlight-repair.ts';
import { proposalHighlights } from '../_shared/example-highlights.ts';
const a = (uk: string, hl: string[]) => ({ example_nb: 'Hesten løper', example_translation_ua: uk, example_highlights_nb: ['hesten'], example_highlights_uk: hl });
test('the fragment takes the spelling of the sentence and the highlight is valid', () => {
  const raw = a('Мати-й-мачуха росте.', ['мати-й-мачуха']); assert.throws(() => proposalHighlights(raw));
  const t = tidyHighlightAnswer(raw); assert.deepEqual([t.example_highlights_nb, t.example_highlights_uk], [['Hesten'], ['Мати-й-мачуха']]); proposalHighlights(t); assert.deepEqual(raw.example_highlights_uk, ['мати-й-мачуха']);
});
test('exact words, other words, parts of words and two possible places are left alone', () => {
  for (const [uk, hl] of [['Рости і рости.', ['рости']], ['Кінь біжить.', ['віз']], ['Конюшина росте.', ['кон']], ['Ще Раз і ще рАз.', ['ЩЕ РАЗ']], ['Кінь.', []]] as const) assert.deepEqual(sameLetters(uk, [...hl]), [...hl], uk);
  assert.equal(sameLetters('x', null), null);
});
