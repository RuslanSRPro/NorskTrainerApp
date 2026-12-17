// C-1207-09 (decided 08.12.2026): one cost row per AI call of a request (stage, model, effort, risk group, tokens).
//   node --experimental-transform-types --test supabase/functions/tests/c1207-09-ai-usage.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import test from 'node:test';
import assert from 'node:assert/strict';
import { reviewExpressions, generateExpressions } from '../ai-enrichment-worker/expression-ai.ts';
import { newAiUsageScope, withAiUsage, geminiTokens, openaiTokens } from '../ai-enrichment-worker/ai-usage.ts';

const T = ['translation_ua', 'translation_en'];
const mk = (ref: number, lemma: string, extra: Record<string, unknown> = {}) => ({ ref, lemma, pos: 'expression', missing: T,
  context: JSON.stringify({ basis: 'expression', pos: 'expression', lemma, definitions: ['x'], sources: [{ provider: 'NAOB', slug: 'x_1' }], ...extra }),
  answer: { lemma, translation_ua: ['переклад'], translation_en: ['translation'] } });
const verdict = (ref: number, lemma: string) => ({ ref, lemma, meaning_uk: true, meaning_en: true, natural_uk: true, example_sense: true,
  example_translation: true, target_realized: true, form_supported: true, highlights: true, highlights_nb: true, highlights_uk: true,
  reason: '', translation_reason: '', example_reason: '', uk_scope_supported: true, en_scope_supported: true, uk_well_formed: true,
  same_selected_sense: true, quality_reason: '',
  translation_pairs: [{ index: 0, sense_ref: '', uk_supported: true, uk_well_formed: true, en_supported: true, same_sense: true, reason: '' }] });
const usage = { input_tokens: 1000, input_tokens_details: { cached_tokens: 400 }, output_tokens: 300, output_tokens_details: { reasoning_tokens: 200 } };

async function withModel(items: any[], fail: string | null, run: () => Promise<void>) {
  const fetch0 = globalThis.fetch, deno0 = (globalThis as any).Deno;
  (globalThis as any).Deno = { env: { get: () => 'k' } };
  globalThis.fetch = (async (_u: unknown, init: any) => {
    const body = JSON.parse(init.body);
    const mine = items.filter(v => body.input.includes(`"lemma":"${v.lemma}"`));
    if (fail && mine.some(v => v.lemma === fail)) { const e = new Error('The signal has been aborted'); e.name = 'TimeoutError'; throw e; }
    return new Response(JSON.stringify({ status: 'completed', usage, output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: mine }) }] }] }));
  }) as any;
  try { await run(); } finally { globalThis.fetch = fetch0; (globalThis as any).Deno = deno0; }
}

test('a review records one row per model call: the low batch and each high item, with tokens and risk group', async () => {
  const inputs = [mk(0, 'gå som på egg'), mk(1, 'være blå for'), mk(2, 'fint skal det være', { no_definition: true })];
  const scope = newAiUsageScope();
  await withModel(inputs.map(i => verdict(i.ref, i.lemma)), null, () => withAiUsage(scope, async () => { await leased(reviewExpressions)(inputs as any); }));
  const low = scope.rows.find(r => r.effort === 'low')!, high = scope.rows.find(r => r.effort === 'high')!;
  assert.equal(scope.rows.length, 2);
  assert.deepEqual([low.stage, low.items, low.risk_group, low.outcome], ['expression_review', 2, null, 'ok']);
  assert.deepEqual([high.stage, high.items, high.risk_group, high.model], ['expression_review', 1, 'no_definition', 'gpt-6-luna']);
  assert.deepEqual([high.input_tokens, high.cached_tokens, high.output_tokens, high.reasoning_tokens], [1000, 400, 300, 200]);
});

test('a timed-out call is recorded too (outcome timeout, no tokens); nothing is recorded outside a request scope', async () => {
  const inputs = [mk(0, 'fint skal det være', { no_definition: true })];
  const scope = newAiUsageScope();
  await withModel(inputs.map(i => verdict(i.ref, i.lemma)), 'fint skal det være', () => withAiUsage(scope, async () => { await leased(reviewExpressions)(inputs as any); }));
  assert.equal(scope.rows.length, 1);
  assert.deepEqual([scope.rows[0].outcome, scope.rows[0].input_tokens], ['timeout', null]);
  const other = newAiUsageScope();
  await withModel(inputs.map(i => verdict(i.ref, i.lemma)), null, async () => { await leased(reviewExpressions)(inputs as any); });
  assert.equal(other.rows.length, 0);
});

test('generation is recorded as expression_generation; parallel request scopes never mix', async () => {
  const a = newAiUsageScope(), b = newAiUsageScope();
  const gen = [{ ref: 0, lemma: 'fare feil', translation_ua: ['x'], translation_en: ['y'], example_nb: '', example_translation_ua: '' }];
  await withModel(gen, null, async () => {
    await Promise.all([
      withAiUsage(a, async () => { await generateExpressions([{ ref: 0, lemma: 'fare feil', missing: T, authoritative_dictionary_context: '{}' }]).catch(() => null); }),
      withAiUsage(b, async () => { await leased(reviewExpressions)([mk(0, 'gå som på egg')] as any); }),
    ]);
  });
  assert.deepEqual(a.rows.map(r => r.stage), ['expression_generation']);
  assert.deepEqual(b.rows.map(r => r.stage), ['expression_review']);
});

test('token normalisation: Gemini output = candidates + thinking; OpenAI output already includes reasoning', () => {
  assert.deepEqual(geminiTokens({ promptTokenCount: 50, cachedContentTokenCount: 10, candidatesTokenCount: 20, thoughtsTokenCount: 5 }),
    { input_tokens: 50, cached_tokens: 10, output_tokens: 25, reasoning_tokens: 5 });
  assert.deepEqual(openaiTokens(usage), { input_tokens: 1000, cached_tokens: 400, output_tokens: 300, reasoning_tokens: 200 });
  assert.deepEqual(openaiTokens(null), { input_tokens: null, cached_tokens: null, output_tokens: null, reasoning_tokens: null });
});
