// C-1218-35: the supplementary block of a Lexin Ukr-lem text (left of «|») lists its forms by spaces for every part of speech.
// Fixture: the real texts of the cache 18.12 (31 texts with such a part + 12 control texts whose block is an infinitive list).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { cleanTranslationSenseGroups, cleanTranslationVariants, splitSupplementaryPart, supplementaryTails } from '../_shared/lexin-translation-text.ts';

const cases: { kind: string; id: number; tx: string; groups: string[][]; variants: string[] }[] =
  JSON.parse(fs.readFileSync(new URL('./fixtures/c1218-35-lexin-supplementary.json', import.meta.url), 'utf8'));

test('naturlig 3165: «щирий природній» is two forms, not one variant', () => {
  assert.deepEqual(cleanTranslationSenseGroups('щирий природній |природний, непідробний'), [['природний', 'непідробний', 'щирий', 'природній']]);
  assert.deepEqual(cleanTranslationVariants('щирий природній |природний, непідробний'), ['щирий', 'природній', 'природний', 'непідробний']);
});

test('a phrase of the block stays whole when a displayed phrase explains its words', () => {
  assert.deepEqual(cleanTranslationSenseGroups('розвести гармидер влаштувати безлад |влаштовувати безлад,  розводити гармидер'),
    [['влаштовувати безлад', 'розводити гармидер', 'розвести гармидер', 'влаштувати безлад']]);
  assert.deepEqual(cleanTranslationSenseGroups('їздити верхи проїхатися верхи|їхати верхи'), [['їхати верхи', 'їздити верхи', 'проїхатися верхи']]);
  assert.deepEqual(cleanTranslationSenseGroups('заглибитися, добратися до суті розібратися|заглиблюватися, добиратися до суті, розбиратися'),
    [['заглиблюватися', 'добиратися до суті', 'розбиратися', 'заглибитися', 'добратися до суті', 'розібратися']]);
  assert.deepEqual(cleanTranslationSenseGroups('побачити знову, зустріти знову|бачити знову, зустрічати знову'),
    [['бачити знову', 'зустрічати знову', 'побачити знову', 'зустріти знову']]);
  assert.ok(cleanTranslationSenseGroups('вдягти, одягти, вдягати, вдягнути, одягнути, взути, узути, взувати узувати, взяти на себе|одягати, взувати; брати на себе')[0].includes('взяти на себе'));
});

test('a function word left alone with no displayed phrase is ambiguous: the part stays as it was', () => {
  assert.deepEqual(splitSupplementaryPart('всередині у', supplementaryTails(['усередині', 'в'])), ['всередині у']);
  assert.deepEqual(splitSupplementaryPart('скиба окраєць', supplementaryTails(['скибка', 'шматок'])), ['скиба', 'окраєць']);
});

test('every case of the cache: the result is pinned; the infinitive lists (control) are as before', () => {
  assert.equal(cases.filter((c) => c.kind === 'supplementary').length, 31);
  for (const c of cases) {
    assert.deepEqual(cleanTranslationSenseGroups(c.tx), c.groups, `${c.id} ${c.tx}`);
    assert.deepEqual(cleanTranslationVariants(c.tx), c.variants, `${c.id} ${c.tx}`);
    if (c.kind === 'control') assert.deepEqual(c.groups, (c as any).old_groups, `control ${c.id} changed`);
  }
  // no variant of the block is lost: every word of the source is in the result
  for (const c of cases) {
    const words = c.tx.replace(/[|,;()]/g, ' ').split(/\s+/).filter(Boolean).map((w) => w.toLowerCase());
    const out = c.groups.flat().join(' ').toLowerCase().replace(/[()]/g, ' ').split(/\s+/);
    for (const w of words) assert.ok(out.includes(w), `${c.id}: «${w}» lost`);
  }
});
