// C-1215-04: a basis that only changed its SHAPE is the same basis; a changed content is still lost. The problem text is one line.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1215-04-basis-shape.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisContinuity, basisLossText, comparableExplanation } from '../ai-enrichment-worker/retire-policy.ts';
import { normalizeSenseAnswer } from '../ai-enrichment-worker/pos-sense-guard.ts';

const src = (article: string) => ({ provider: 'Ordbokene', dictionary: 'bm', article_id: article });
const one = (article: string, text: string) => JSON.stringify({ basis: 'expression', definitions: [text], sources: [src(article)] });
const split = (article: string, defs: string[]) => JSON.stringify({ basis: 'expression', definitions: defs, sources: [src(article)],
  senses: defs.map((d, i) => ({ ref: `o:${i}`, source: 'Ordbokene', definition: d, address: { ...src(article), position: i + 1 } })) });
const old = (context: string, ref: string) => ({ sense_ref: ref, review: { approved_proposal: { context: JSON.parse(context), answer: { sense_refs: ['o:0', 'o:1'] } } } });

test('one definition stored as several explanations and now joined: proven for each of its translations (live: 15.12.2026)', () => {
  for (const [article, defs] of [['105575', ['fra forstanden', 'tullete, forstyrret']], ['105574', ['bruke ukontrollert mye', 'sløse, ødsle bort']],
    ['131036', ['like i svært liten grad', 'mislike']]] as [string, string[]][]) for (const ref of ['o:0', 'o:1']) {
    const r = basisContinuity(old(split(article, defs), ref), one(article, defs.join('; ')));
    assert.deepEqual([r.lost, r.mode], [false, 'content'], article + ref);
  }
});
test('anything added, removed, reordered is not the same basis (D116, 17.12: reviewed again, was lost); another article is lost', () => {
  const o = old(split('9', ['a b', 'c d']), 'o:0');
  for (const today of ['a b; c d; e f', 'a b', 'c d; a b', 'a b; c x']) {
    const r = basisContinuity(o, one('9', today)); assert.deepEqual([r.lost, r.mode], [false, today === 'a b' ? 'content' : 'changed'], today);   // «a b» alone is exactly the selected sense
  }
  assert.equal(basisContinuity(o, one('8', 'a b; c d')).reason, 'other_source');
  assert.equal(basisContinuity(old(split('9', ['a b', 'c d']), 'o:0'), split('9', ['a x', 'c d'])).reason, 'explanation_differs');
});
test('an HTML entity is the same letter', () => {
  assert.equal(comparableExplanation('sette alle pengene i &eacute;n innsats'), comparableExplanation('sette alle pengene i én innsats'));
  assert.notEqual(comparableExplanation('en innsats'), comparableExplanation('én innsats'));
});
test('the problem text is one short line', () => {
  const r = basisContinuity(old(split('9', ['a b', 'c d']), 'o:0'), one('9', 'noe helt annet ' + 'x'.repeat(300)));
  const t = basisLossText(r.reason, r.evidence);
  assert.match(t, /^AI_BASIS_LOST: explanation_differs: Ordbokene: «a b» -> «noe helt annet /); assert.ok(t.length < 260 && !/[{}\n]/.test(t), t);
  assert.ok(basisLossText('no_basis_today', {}).length < 100);
});
test('one asked language: two variants become the main one, next to the language the card keeps (beherske, 15.12.2026)', () => {
  const context = JSON.stringify({ lemma: 'beherske', definitions: ['a', 'b'], kept_english_translation: 'be master of' });
  const a = normalizeSenseAnswer(context, ['translation_ua'], { translation_ua: ['володіти', 'контролювати'], translation_en: ['master', 'control'], sense_refs: ['1', '2'] });
  assert.deepEqual([a.translation_ua, a.translation_en], [['володіти'], ['be master of']]);
  const both = { translation_ua: ['x'], translation_en: ['y'] };
  assert.deepEqual(normalizeSenseAnswer(context, ['translation_ua', 'translation_en'], both).translation_en, ['y'], 'both asked: untouched');
});
