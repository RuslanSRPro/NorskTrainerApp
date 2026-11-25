// C-1123-26: deterministic highlight tidy (adjacent fragments as one, no infinitive «å") and the literal repair using it.
import test from 'node:test';
import assert from 'node:assert/strict';
import { tidyFragments, tidyHighlightAnswer, literalHighlightRepair, applyModelHighlightRepair } from '../ai-enrichment-worker/highlight-repair.ts';
test('adjacent fragments separated only by spaces become one (683 cases)', () => {
  assert.deepEqual(tidyFragments('Hva driver du med?', ['driver', 'med'], true), ['driver', 'med']);
  assert.deepEqual(tidyFragments('Foreldrene ga datteren til ekte.', ['ga', 'til ekte'], true), ['ga', 'til ekte']);
  assert.deepEqual(tidyFragments('Hun satte stolen for døra.', ['satte', 'stolen', 'for', 'døra'], true), ['satte stolen for døra']);
  assert.deepEqual(tidyFragments('Han gav ikke fra seg en lyd.', ['gav', 'ikke', 'fra', 'seg', 'en', 'lyd'], true), ['gav ikke fra seg en lyd']);
  assert.deepEqual(tidyFragments('Han kjente etter.', ['kjente', 'etter'], true), ['kjente etter']);
});
test('a leading infinitive «å» is left out of a Norwegian fragment, not out of Ukrainian', () => {
  assert.deepEqual(tidyFragments('Han liker å vaske seg grundig.', ['å vaske seg'], true), ['vaske seg']);
  assert.deepEqual(tidyFragments('Він любить митися.', ['митися'], false), ['митися']);
  assert.deepEqual(tidyFragments('Hun lot elva å renne.', ['å'], true), ['å']); // nothing would be left -> unchanged
});
test('invalid or empty fragments stay as they were (null = no change)', () => {
  assert.equal(tidyFragments('Han kom.', ['gikk'], true), null);
  assert.equal(tidyFragments('Вона вдома.', [], false), null);
  const a = { example_nb: 'Hun er hjemme.', example_translation_ua: 'Вона вдома.', example_highlights_nb: ['er'], example_highlights_uk: [] };
  assert.deepEqual(tidyHighlightAnswer(a), a);
});
test('words between stay separate: «dekket vi av bordet» is not merged across «vi»', () => {
  assert.deepEqual(tidyFragments('Etter middagen dekket vi av bordet.', ['dekket', 'av bordet'], true), ['dekket', 'av bordet']);
});
test('literal and model repair return tidied fragments', () => {
  const answer = { example_nb: 'Hva driver du med?', example_translation_ua: 'Чим ти займаєшся?',
    example_highlights_nb: ['driver', 'med'], example_highlights_uk: ['займаєшся'] };
  assert.deepEqual(literalHighlightRepair(answer).example_highlights_nb, ['driver', 'med']);
  const b = { example_nb: 'Hun satte stolen for døra.', example_translation_ua: 'Вона змусила його зробити вибір.' };
  assert.deepEqual(applyModelHighlightRepair(b, { example_highlights_nb: ['satte', 'stolen for døra'], example_highlights_uk: ['змусила', 'його', 'зробити вибір'] }).example_highlights_uk,
    ['змусила його зробити вибір']);
});
