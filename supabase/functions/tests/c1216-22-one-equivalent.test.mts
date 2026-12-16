// C-1216-22 (D115): one translation is one equivalent. The lines are real ones from the database: refused lists, and lines
// with a comma that are ONE equivalent and stay with the reviewer.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
const { listedEquivalents } = await import('../ai-enrichment-worker/translation-form.ts');
const G = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const { reviewExpressions } = await import('../ai-enrichment-worker/expression-ai.ts');
(globalThis as any).fetch = async () => { throw new Error('a paid review was started'); };

const lists: [string, string][] = [['henger', 'вішалка, причіп'], ['foreta', 'здійснювати, виконувати'], ['foreta', 'to undertake, to carry out'], ['fremstille', 'represent, depict, produce'],
  ['tiltro', 'довіряти (комусь/чомусь), покладатися на (когось/щось)'], ['forlise', 'зазнати краху, потонути'], ['kalles', 'бути названим, бути покликаним'], ['overta', 'перейняти, взяти на себе'],
  ['styre ut', 'обладнати, оснастити'], ['rå grunnen', 'to dominate, to have the upper hand'], ['forefinnes', 'знаходитися, бути присутнім'], ['likefram', 'прямий, простий']];
const one: [string, string][] = [['synsvinkel', 'місце, звідки видно'], ['døpenavn', "ім'я, дане при хрещенні"], ['columbi egg', 'просте, але геніальне рішення'], ['det glade liv', 'безтурботне, веселе життя'],
  ['lyse etter', 'шукати, освітлюючи місцевість'], ['hånd over hånd', 'тягнути, перебираючи руками'], ['ikke vite om en skal le eller gråte', 'не знати, чи сміятися, чи плакати'],
  ['tenke før man taler', 'думати, перш ніж говорити/діяти'], ['stille', 'заспокоювати (біль, голод)'], ['overføre', 'transfer (e.g., money, information)'], ['det er sant', 'Oh, right!'],
  ['øye for øye, tann for tann', 'око за око, зуб за зуб'], ['spise og drikke', 'їсти, пити'], ['snakke bort', 'балакати, щоб минув час'], ['så sant', 'за умови, що'], ['gå ut', 'вийти']];
test('a list of equivalents is recognised by its form', () => { for (const [lemma, t] of lists) assert.ok(listedEquivalents(t, lemma, 'verb'), t); });
test('a comma inside one equivalent is left to the reviewer', () => { for (const [lemma, t] of one) assert.equal(listedEquivalents(t, lemma, 'verb'), null, t); });

const word = (answer: any, missing: string[], extra: any = {}) => ({ ref: 0, lemma: 'henger', pos: 'noun', missing, answer: { lemma: 'henger', ...answer },
  context: JSON.stringify({ dictionary: 'bm', provider: 'Ordbokene', lemma: 'henger', pos: 'noun', article_id: '23205', definitions: ['innretning til å henge noe på'], examples: [],
    senses: [{ sense_id: '23205:2', ref: '23205:2', definitions: ['innretning til å henge noe på'], examples: [] }], ...extra }) });
test('word: a list in either language is refused before any paid review, with the rule in words for the next generation', async () => {
  for (const [uk, en, named] of [['вішалка, причіп', 'hanger', 'вішалка, причіп'], ['вішалка', 'hanger, trailer', 'hanger, trailer']]) {
    let seen: any = null;
    const input: any = word({ translation_ua: [uk], translation_en: [en], sense_refs: ['23205:2'] }, ['translation_ua', 'translation_en']);
    for (const provider of ['gemini', 'openai'] as const) {
      const d = await G.reviewGenerated([input], undefined, (_r: number, e: any) => { seen = e; }, provider);
      assert.equal(d.get(0), 'AI_SINGLE_TRANSLATION_REQUIRED'); assert.match(seen.detail, /ONE_EQUIVALENT_REQUIRED/); assert.ok(seen.detail.includes(named));
    }
  }
});
test('expression: the same rule, no paid review', async () => {
  let seen: any = null; const context = JSON.stringify({ basis: 'expression', lemma: 'styre ut', pos: 'expression', definitions: ['utstyre'], examples: [] });
  const d = await reviewExpressions([{ ref: 0, lemma: 'styre ut', pos: 'expression', context, missing: ['translation_ua', 'translation_en'],
    answer: { translation_ua: ['обладнати, оснастити'], translation_en: ['equip'] } } as any], undefined, (_r, e) => { seen = e; });
  assert.equal(d.get(0), 'AI_SINGLE_TRANSLATION_REQUIRED'); assert.match(seen.detail, /«обладнати, оснастити» lists 2/);
});
test('a dictionary translation the card keeps is never judged by the rule', () => {
  const input: any = word({ translation_ua: ['вішалка'], translation_en: ['hanger, peg'], sense_refs: ['23205:2'] }, ['translation_ua'], { kept_english_translation: 'hanger, peg' });
  assert.notEqual(G.sourceSenseError(input), 'AI_SINGLE_TRANSLATION_REQUIRED');
});
test('two separate translations of two named senses stay allowed', () => {
  const senses = [{ sense_id: '23205:2', ref: '23205:2', definitions: ['innretning til å henge noe på'], examples: [] }, { sense_id: '23205:3', ref: '23205:3', definitions: ['tilhenger'], examples: [] }];
  const input: any = word({ translation_ua: ['вішалка', 'причіп'], translation_en: ['hanger', 'trailer'], sense_refs: ['23205:2', '23205:3'] }, ['translation_ua', 'translation_en'], { senses });
  assert.equal(G.sourceSenseError(input), null);
});
