// C-1211-01: the three write gates that compare a stored review with today's context compare JSON by content:
// expressionEvidence (expressions), createTranslationBinding (words, CONTEXT_CHANGED_AFTER_REVIEW) and
// createAiExampleBinding (word examples). The order of an object's keys does not count (a verdict read back from jsonb);
// the order of array elements, a missing field and a changed value still refuse the write.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1211-01-canonical-context.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
const { sameJson } = await import('../_shared/canonical-json.ts');
const { expressionEvidence } = await import('../ai-enrichment-worker/expression-quality.ts');
const { QUALITY_VERSION } = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const { createTranslationBinding, AI_QUALITY_VERSION } = await import('../_shared/ai-review-binding.ts');
const { createAiExampleBinding } = await import('../_shared/example-evidence.ts');

// jsonb as PostgreSQL stores it: keys shorter first, then by bytes; arrays keep their order
function jsonb(v: any): any {
  if (Array.isArray(v)) return v.map(jsonb);
  if (v && typeof v === 'object') return Object.fromEntries(Object.keys(v).filter((k) => v[k] !== undefined)
    .sort((a, b) => a.length - b.length || (a < b ? -1 : a > b ? 1 : 0)).map((k) => [k, jsonb(v[k])]));
  return v;
}
const mutations: Array<[string, (c: any) => any]> = [
  ['array order', (c) => ({ ...c, definitions: [...c.definitions].reverse() })],
  ['missing field', (c) => { const { examples, ...rest } = c; return rest; }],
  ['changed value', (c) => ({ ...c, examples: [c.examples[0] + '!'] })],
  ['changed nested value', (c) => ({ ...c, example_morphology: { ...c.example_morphology, forms: [{ form_key: 'present', value: 'setter!' }] } })],
];
const nested = { source: 'Ordbokene', via: 'expression_root', status: 'available', forms: [{ form_key: 'present', value: 'setter' }] };

test('sameJson: key order ignored; array order, a missing field, null vs absent and a changed value counted', () => {
  assert.equal(sameJson({ a: 1, b: { c: [1, 2], d: null } }, { b: { d: null, c: [1, 2] }, a: 1 }), true);
  assert.equal(sameJson({ a: [1, 2] }, { a: [2, 1] }), false);
  assert.equal(sameJson({ a: 1, b: 2 }, { a: 1 }), false);
  assert.equal(sameJson({ a: null }, {}), false);
  assert.equal(sameJson({ a: undefined }, {}), true, 'undefined is absent, as in JSON.stringify');
  assert.equal(sameJson({ a: '1' }, { a: 1 }), false);
  assert.equal(sameJson(undefined, {}), false);
});

test('expressionEvidence: a verdict read back from jsonb is written; every content change still refuses it', () => {
  const ctx = { basis: 'expression', expression_id: 'e1', lemma: 'sette på glid', pos: 'expression',
    definitions: ['få i gang', 'få til å snakke'], examples: ['Vinen satte samtalen på glid.'], example_morphology: nested };
  const review = (context: any) => ({ status: 'accepted', version: QUALITY_VERSION,
    approved_proposal: { context: jsonb(context), missing: ['translation_ua'], answer: { translation_ua: ['розговорити когось'] } } });
  const content = { language_code: 'uk' as const, translation: 'розговорити когось' };
  assert.notEqual(JSON.stringify(jsonb(ctx)), JSON.stringify(ctx), 'the order really differs');
  assert.equal((expressionEvidence(JSON.stringify(ctx), review(ctx), 'e1', content) as any).status, 'ai_reviewed');
  for (const [name, change] of mutations) {
    assert.throws(() => expressionEvidence(JSON.stringify(change(ctx)), review(ctx), 'e1', content), /AI_EXPRESSION_REVIEW_REQUIRED/, name);
  }
});

const wordCtx = { dictionary: 'bm', provider: 'Ordbokene', lemma: 'styr', pos: 'noun', article_id: '57976',
  definitions: ['orden', 'kontroll'], examples: ['ha styr på noe'], example_morphology: nested };
const wordReview = (context: any, missing: string[], answer: any) => ({ version: AI_QUALITY_VERSION, status: 'accepted', provider: 'gemini',
  model: 'gemini-x', reason: 'ok', reviewed_at: '2026-12-10T16:08:36.706Z',
  approved_proposal: { context: jsonb(context), missing, answer } });

test('createTranslationBinding: key order ignored; content changes -> CONTEXT_CHANGED_AFTER_REVIEW', () => {
  const r = wordReview(wordCtx, ['translation_ua'], { translation_ua: ['порядок'] });
  const id = { lexemeId: 'l1', languageCode: 'uk' as const, value: 'порядок' };
  assert.equal(createTranslationBinding(JSON.stringify(wordCtx), r, id).article_id, '57976');
  for (const [name, change] of mutations) {
    assert.throws(() => createTranslationBinding(JSON.stringify(change(wordCtx)), r, id), /CONTEXT_CHANGED_AFTER_REVIEW/, name);
  }
});

test('createAiExampleBinding: key order ignored; content changes refuse the example', () => {
  const r = wordReview(wordCtx, ['example'], { example_nb: 'Hun har god styr på økonomien.', example_translation_ua: 'Вона добре контролює фінанси.' });
  const id = { lexemeId: 'l1', exampleNb: 'Hun har god styr på økonomien.', translationUk: 'Вона добре контролює фінанси.' };
  assert.equal(createAiExampleBinding(JSON.stringify(wordCtx), r, id).article_id, '57976');
  for (const [name, change] of mutations) {
    assert.throws(() => createAiExampleBinding(JSON.stringify(change(wordCtx)), r, id), /AI_REVIEWED_EXAMPLE_MISMATCH/, name);
  }
});
