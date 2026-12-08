// C-1207-07 (decided 08.12.2026): the reviewer of reviewExpressions can be chosen only by the review experiment; the
// pipeline call (no reviewer passed) sends exactly what it sent before.
//   node --experimental-transform-types --test supabase/functions/tests/c1207-07-review-experiment.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { reviewExpressions } from '../ai-enrichment-worker/expression-ai.ts';

const quality = { uk_scope_supported: true, en_scope_supported: true, uk_well_formed: true, same_selected_sense: true, quality_reason: '' };
const input = { ref: 0, lemma: 'en sterk en', pos: 'expression', missing: ['translation_ua', 'translation_en'],
  context: JSON.stringify({ basis: 'expression', expression_id: 'expr', lemma: 'en sterk en', pos: 'expression',
    definitions: ['en (sterk) dram'], sources: [{ provider: 'NAOB', slug: 'en_2' }] }),
  answer: { translation_ua: ['чарка міцного'], translation_en: ['a stiff drink'] } };
const verdict = { ref: 0, lemma: 'en sterk en', meaning_uk: true, meaning_en: true, natural_uk: true, example_sense: true,
  example_translation: true, target_realized: true, form_supported: true, highlights: true, highlights_nb: true, highlights_uk: true,
  reason: '', translation_reason: '', example_reason: '', ...quality,
  translation_pairs: [{ index: 0, sense_ref: '', uk_supported: true, uk_well_formed: true, en_supported: true, same_sense: true, reason: '' }] };

async function capture(run: () => Promise<void>) {
  const sent: any[] = [];
  const fetch = globalThis.fetch; const deno = (globalThis as any).Deno;
  (globalThis as any).Deno = { env: { get: () => 'test-key' } };
  globalThis.fetch = (async (url: unknown, init: any) => {
    const body = JSON.parse(String(init?.body));
    sent.push({ url: String(url), body });
    const response = body.contents
      ? { candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify({ items: [verdict] }) }] } }], usageMetadata: { totalTokenCount: 10 } }
      : { status: 'completed', usage: { total_tokens: 10 }, output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: [verdict] }) }] }] };
    return new Response(JSON.stringify(response));
  }) as typeof fetch;
  try { await run(); } finally { globalThis.fetch = fetch; (globalThis as any).Deno = deno; }
  return sent;
}

test('pipeline call: OpenAI gpt-6-luna, effort low, evidence as before', async () => {
  let ev: any = null;
  const sent = await capture(async () => { assert.equal((await reviewExpressions([input], (_r, e) => { ev = e; })).get(0), null); });
  assert.equal(sent.length, 1);
  assert.match(sent[0].url, /api\.openai\.com/);
  assert.equal(sent[0].body.model, 'gpt-6-luna');
  assert.deepEqual(sent[0].body.reasoning, { effort: 'low' });
  assert.deepEqual([ev.provider, ev.model, ev.effort], ['openai', 'gpt-6-luna', 'low']);
});

test('experiment: effort medium is sent; usage is reported', async () => {
  const usage: any[] = [];
  const sent = await capture(async () => { await reviewExpressions([input], undefined, undefined,
    { provider: 'openai', model: 'gpt-6-luna', effort: 'medium', onUsage: (u) => usage.push(u) }); });
  assert.deepEqual(sent[0].body.reasoning, { effort: 'medium' });
  assert.equal(usage.length, 1);
  assert.equal(usage[0].effort, 'medium');
});

test('experiment: Gemini reviewer - same prompt, schema converted (upper-case types, no additionalProperties)', async () => {
  let ev: any = null;
  const pipeline = await capture(async () => { await reviewExpressions([input]); });
  const sent = await capture(async () => { assert.equal((await reviewExpressions([input], (_r, e) => { ev = e; }, undefined,
    { provider: 'gemini', model: 'gemini-2.5-pro' })).get(0), null); });
  assert.match(sent[0].url, /gemini-2\.5-pro:generateContent/);
  assert.equal(sent[0].body.contents[0].parts[0].text, pipeline[0].body.input);
  const schema = sent[0].body.generationConfig.responseSchema;
  assert.equal(schema.type, 'OBJECT');
  assert.equal(JSON.stringify(schema).includes('additionalProperties'), false);
  assert.equal(schema.properties.items.items.properties.translation_pairs.type, 'ARRAY');
  assert.deepEqual([ev.provider, ev.model, ev.effort], ['gemini', 'gemini-2.5-pro', null]);
  assert.equal(sent[0].body.generationConfig.temperature, 0);
});

test('experiment: Gemini 3 model - temperature is not sent (deprecated)', async () => {
  const sent = await capture(async () => { await reviewExpressions([input], undefined, undefined,
    { provider: 'gemini', model: 'gemini-3.1-pro-preview' }); });
  assert.match(sent[0].url, /gemini-3\.1-pro-preview:generateContent/);
  assert.equal('temperature' in sent[0].body.generationConfig, false);
});
