// C-1218-05 (control job 7c20e37a): the ready Ukrainian sentences of Lexin, the order of its variants, proof of the part of speech
// without a table of forms. The entries below are shortened answers of Lexin itself.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { pairLexinExample, lexinExampleEvidence } from '../_shared/example-evidence.ts';
import { aspectPairsPlaced } from '../_shared/lexin-order.ts';
import { carryLexinAiTranslations } from '../_shared/lexin-ai-translation-carry.ts';
import { exampleNeed, cardSenseCheck } from '../ai-enrichment-worker/card-example-need.ts';
import { translationPosReason } from '../ai-enrichment-worker/translation-form.ts';
import { CONTENT_RULES_VERSION } from '../ai-enrichment-worker/translation-review-policy.ts';
const nb = (sub_id: number, text: string, index: number | null = null, type = 'E-eks', id = 1) => ({ id, sub_id, type, index, text });
const uk = (index: number | null, text: string, sub_id = 300 + Number(index), id = 1) => ({ id, sub_id, type: 'Ukr-eks', index, text });
const pairs = (n: any[], u: any[]) => n.map((e) => { const p = pairLexinExample(e, n, u); return p.entry?.text ?? p.status; });
test('the Ukrainian number is the place of the Norwegian sentence: the order of sub_id, whatever the order and type of the rows', () => {
  const gratis = [nb(150, 'gratis adgang', null, 'N-eks'), nb(91, 'få noe gratis'), nb(121, 'gratis kost og losji', null, 'N-eks')];
  assert.deepEqual(pairs(gratis, [uk(0, 'отримувати щось задарма'), uk(2, 'безкоштовний вхід'), uk(1, 'безплатне харчування')]), ['безкоштовний вхід', 'отримувати щось задарма', 'безплатне харчування']);
  assert.deepEqual(pairs([nb(90, 'a'), nb(121, 'b'), nb(152, 'c')], [uk(0, 'а'), uk(2, 'в')]), ['а', 'missing_translation', 'в'], 'a gap (stilling): the middle sentence has none, the last keeps its own');
  assert.deepEqual(pairs([nb(90, 'a'), nb(90, 'a')], [uk(0, 'а'), uk(0, 'а', 301)]), ['а', 'а'], 'the same row or text twice is one');
  assert.deepEqual(pairs([nb(90, 'a', 0), nb(120, 'b', 1)], [uk(0, 'а'), uk(1, 'б')]), ['а', 'б'], 'numbered on both sides: as before');
});
test('nothing is paired when the entry does not prove the places', () => {
  const two = [nb(90, 'a'), nb(120, 'b')];
  assert.deepEqual(pairs(two, [uk(0, 'а'), uk(5, 'е')]), ['missing_index', 'missing_index'], 'a number beyond the sentences');
  assert.deepEqual(pairs(two, [uk(null, 'а'), uk(1, 'б')]), ['missing_index', 'missing_index']);
  assert.deepEqual(pairs([nb(90, 'a', 1), nb(120, 'b')], [uk(0, 'а'), uk(1, 'б')])[1], 'missing_index', 'a Norwegian number against its place');
  assert.deepEqual(pairs([{ ...nb(90, 'a'), sub_id: null }, nb(120, 'b')], [uk(0, 'а'), uk(1, 'б')]), ['missing_index', 'missing_index']);
  assert.deepEqual(pairs(two, [uk(0, 'а'), uk(0, 'інше', 301)]), ['ambiguous_index', 'missing_translation']);
  assert.deepEqual(pairs(two, []), ['missing_translation', 'missing_translation']); assert.deepEqual(pairs(two, [uk(0, 'а', 300, 2)]), ['missing_translation', 'missing_translation'], 'another entry');
});
test('C-1218-06: one place with two different sentences pairs nothing in the entry; the same sentence twice is one', () => {
  assert.deepEqual(pairs([nb(90, 'Bilen går.'), nb(90, 'Barnet sover.')], [uk(0, 'Дитина спить.')]), ['ambiguous_place', 'ambiguous_place']);
  assert.deepEqual(pairs([nb(90, 'a'), nb(90, 'b'), nb(120, 'c')], [uk(0, 'а'), uk(1, 'в')]), ['ambiguous_place', 'ambiguous_place', 'ambiguous_place']);
  assert.deepEqual(pairs([nb(90, 'a'), nb(90, ' a '), nb(120, 'c')], [uk(0, 'а'), uk(1, 'в')]), ['а', 'а', 'в']);
});
test('the sentence of Lexin replaces an earlier AI translation of the same sentence, with its proof', () => {
  const n = [nb(111, 'blir det servering i selskapet?', null, 'N-eks')], pair = pairLexinExample(n[0], n, [uk(0, 'чи будуть на вечірці закуски?')]);
  const ev: any = lexinExampleEvidence({ lexemeId: 'L', expressionId: null, lemma: 'servering', pos: 'noun', entryPos: 'noun', url: 'u' }, n[0], pair);
  assert.deepEqual([ev.source.pairing_status, ev.source.pairing_method, ev.source.translation.index], ['matched', 'same_entry_place', 0]);
  const old = { language_code: 'nb', example_text: n[0].text, translation_uk: 'Чи буде сервірування?', enrichment_evidence: { ai_translation: { version: 'd10_lexin_example_ai_translation_v2' }, card_sense_check: { status: 'accepted' } } };
  const r: any = carryLexinAiTranslations([{ language_code: 'nb', example_text: n[0].text, translation_uk: pair.entry.text, enrichment_evidence: ev }], [old]).rows[0];
  assert.deepEqual([r.translation_uk, r.enrichment_evidence.ai_translation, r.enrichment_evidence.card_sense_check], ['чи будуть на вечірці закуски?', undefined, undefined]);
});
test('only an aspect pair changes the order of Lexin', () => {
  const burde = ['повинен', 'слід'], skifte = ['обміняти', 'замінити', 'обмінювати', 'замінювати'];
  for (const p of [[], null, [['слід', 'вигадане']], [['слід']], [['слід', 'слід']]]) assert.deepEqual(aspectPairsPlaced(burde, p), burde);
  assert.deepEqual(aspectPairsPlaced(skifte, [['замінювати', 'замінити'], ['обмінювати', 'обміняти']]), ['обмінювати', 'обміняти', 'замінювати', 'замінити']);
  assert.deepEqual(aspectPairsPlaced(skifte, [['обмінювати', 'обміняти'], ['замінювати', 'обміняти']]), ['обмінювати', 'обміняти', 'замінити', 'замінювати'], 'a word stands in one pair');
});
test('a Lexin pair found fitting under earlier rules is judged again and does not stand for a checked example', () => {
  const check = { ...cardSenseCheck('accepted', { uk: 'т', senseRef: null }, { example_nb: 'nb', translation_uk: 'uk' }), rules: undefined as any };
  const need = (rules: any) => { const n = exampleNeed([{ id: 'p', source: 'lexin', example_text: 'nb', translation_uk: 'uk', enrichment_evidence: { card_sense_check: { ...check, rules }, ai_translation: {} } }, { id: 'a', source: 'ai_fallback', example_text: 'x', translation_uk: 'y', enrichment_evidence: {} }] as any,
    [{ id: 'p', sense_class: 'checked', translated: true, basis_value: 'т', basis_sense_ref: null }, { id: 'a', sense_class: 'own', translated: true, basis_value: 'т', basis_sense_ref: null }] as any,
    { revalidateAi: true, stale: () => false, translated: () => true, norwegian: () => true, cardIsWord: true }); return [n.usable, n.candidates.map((x: any) => x.id)]; };
  const three = ['c', 'a', 'b'].map((id, i) => ({ id, source: 'lexin', source_entry_id: 1, example_text: id, translation_uk: id, updated_at: `2026-0${i + 1}`, enrichment_evidence: { source: { example: { sub_id: { a: 90, b: 120, c: 150 }[id] } } } }));
  assert.deepEqual(exampleNeed(three as any, [], { revalidateAi: true, stale: () => false, translated: () => true, norwegian: () => true, cardIsWord: true }).candidates.map((x: any) => x.id), ['a', 'b'], 'the order of Lexin');
  assert.deepEqual(need(undefined), [false, ['p']]); assert.deepEqual(need(CONTENT_RULES_VERSION), [true, []]);
});
test('an adjective whose ending always declines is judged by its form also without a table of forms', () => {
  const r = (lemma: string, t: string) => translationPosReason({ translation_ua: [t] }, ['translation_ua'], 'adjective', lemma, null) !== null;
  for (const [l, t] of [['motvillig', 'несхильно'], ['morsom', 'весело'], ['politisk', 'політично'], ['arbeidsløs', 'безробіття']]) assert.ok(r(l, t), l);
  for (const [l, t] of [['gratis', 'безкоштовно'], ['gøy', 'весело'], ['bra', 'добре'], ['ille', 'погано'], ['motvillig', 'неохочий'], ['motvillig', 'без бажання']]) assert.ok(!r(l, t), l);
});
