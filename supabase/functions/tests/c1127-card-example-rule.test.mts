// C-1127 card example rule (27.11.2026): enrichment decides "the card has its example" by the same rule it is shown.
// node --experimental-strip-types --test supabase/functions/tests/c1127-card-example-rule.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { exampleNeed, cardSenseCheck, isVerdict, oldAiExamplePair } from '../ai-enrichment-worker/card-example-need.ts';
import { carryLexinAiTranslations } from '../_shared/lexin-ai-translation-carry.ts';

const tr = (r: any) => !!(r.translation_uk && /\p{L}/u.test(r.translation_uk));
const opts = (o: any = {}) => ({ revalidateAi: true, stale: () => false, translated: tr, norwegian: (r: any) => !!r.example_text, cardIsWord: true, ...o });
const veg = { id: 'v', source: 'lexin', example_text: 'friske grønnsaker', translation_uk: 'свіжі овочі' };
const own = { id: 'o', source: 'lexin', example_text: 'Jeg leser en bok.', translation_uk: null };
const aiOwn = { id: 'a', source: 'ai_fallback', example_text: 'Han er frisk igjen.', translation_uk: 'Він знову здоровий.' };

test('a translated example of unknown sense is not "present": it is a candidate for the review', () => {
  const n = exampleNeed([veg], [{ id: 'v', sense_class: 'unknown', translated: true }], opts());
  assert.equal(n.usable, false); assert.equal(n.authoritative, false);
  assert.deepEqual(n.candidates.map((c) => c.id), ['v']);
});
test('a Lexin pair of another sense is neither present nor a candidate (the card gets its own example)', () => {
  const n = exampleNeed([veg], [{ id: 'v', sense_class: 'other', translated: true }], opts());
  assert.equal(n.usable, false); assert.deepEqual(n.candidates, []);
});
test('an accepted check makes the pair present; a refused one never comes back as a candidate', () => {
  assert.equal(exampleNeed([veg], [{ id: 'v', sense_class: 'checked', translated: true }], opts()).usable, true);
  const r = exampleNeed([veg], [{ id: 'v', sense_class: 'refused', translated: true }], opts());
  assert.equal(r.usable, false); assert.deepEqual(r.candidates, []);
});
test('own Lexin sentence without translation: step 12 translates it, no AI example (words only)', () => {
  const n = exampleNeed([own], [{ id: 'o', sense_class: 'own', translated: false }], opts());
  assert.equal(n.usable, false); assert.equal(n.waitForLexinTranslation, true);
  assert.equal(exampleNeed([own], [{ id: 'o', sense_class: 'own', translated: false }], opts({ cardIsWord: false })).waitForLexinTranslation, false);
});
test('in the audit an AI example of the card\'s sense is reviewed again (as before), outside it counts', () => {
  const st = [{ id: 'a', sense_class: 'own' as const, translated: true }];
  assert.equal(exampleNeed([aiOwn], st, opts()).usable, false);
  assert.equal(exampleNeed([aiOwn], st, opts({ revalidateAi: false })).usable, true);
  assert.deepEqual(exampleNeed([aiOwn], [{ id: 'a', sense_class: 'unknown', translated: true }], opts()).candidates, []);   // AI is never a candidate
});
test('the stored check is bound to the pair and to the card translation and sense; no verdict stores nothing', () => {
  const c = cardSenseCheck('refused', { uk: 'здоровий', senseRef: '9001:1' }, { example_nb: ' friske grønnsaker ', translation_uk: 'свіжі овочі' });
  assert.deepEqual([c.status, c.card_translation, c.card_sense_ref, c.example_nb, c.translation_uk],
    ['refused', 'здоровий', '9001:1', 'friske grønnsaker', 'свіжі овочі']);
  assert.equal(isVerdict(null), true); assert.equal(isVerdict('AI_EXAMPLE_REVIEW_REJECTED'), true);
  assert.equal(isVerdict('AI_POS_SENSE_REVIEW_MISSING'), false); assert.equal(isVerdict('AI_CALL_FAILED: timeout'), false);
});
test('the Lexin rewrite carries the check of an unchanged pair, drops it when the Ukrainian sentence changed', () => {
  const check = { status: 'accepted', card_translation: 'свіжий' };
  const prev = [{ language_code: 'nb', example_text: 'friske grønnsaker', translation_uk: 'свіжі овочі', enrichment_evidence: { card_sense_check: check } }];
  const same = carryLexinAiTranslations([{ language_code: 'nb', example_text: 'Friske  grønnsaker', translation_uk: 'свіжі овочі', enrichment_evidence: {} }], prev);
  assert.deepEqual((same.rows[0].enrichment_evidence as any).card_sense_check, check);
  const changed = carryLexinAiTranslations([{ language_code: 'nb', example_text: 'friske grønnsaker', translation_uk: 'свіжа городина', enrichment_evidence: {} }], prev);
  assert.equal((changed.rows[0].enrichment_evidence as any).card_sense_check, undefined);
});

test('an old AI example without a review record is reviewed too (empty highlights), not replaced unseen', () => {
  assert.deepEqual(oldAiExamplePair({ example_text: 'Han måtte klippe av tråden.', translation_uk: 'Йому довелося відрізати нитку.', enrichment_evidence: null }),
    { example_nb: 'Han måtte klippe av tråden.', example_translation_ua: 'Йому довелося відрізати нитку.', example_highlights_nb: [], example_highlights_uk: [] });
  const h = { version: 1, nb: { text: 'A b.', fragments: ['b'] }, uk: { text: 'В г.', fragments: ['г'] } };
  assert.deepEqual(oldAiExamplePair({ example_text: 'A b.', translation_uk: 'В г.', enrichment_evidence: { example_highlights: h } }).example_highlights_nb, ['b']);
  assert.equal(oldAiExamplePair({ example_text: 'A b.', translation_uk: null }), null);
});
