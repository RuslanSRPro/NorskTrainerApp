// C-1203-02 (C): the reviewing models get two new, separate rules: the dictionary form and the agreement of the Ukrainian text
// (adjective cards), and the completeness of the Norwegian example (expressions). The request actually sent is checked here
// with a fake network; the verdicts of the real models on the saved wrong and correct cases are evaluated by the script
// supabase/functions/tests/c1203-02-reviewer-eval.mts (needs the keys, not part of this test).
// node --experimental-transform-types --test supabase/functions/tests/c1203-02-reviewer-prompt.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext } from '../ai-enrichment-worker/expression-quality.ts';
import { reviewExpressions } from '../ai-enrichment-worker/expression-ai.ts';
import { reviewGenerated } from '../ai-enrichment-worker/pos-sense-guard.ts';

const row = { id: 'expr', lemma: 'gripe dypt i [pungen|lommene]', pos: 'expression', raw_sources: { source: 'NAOB', source_type: 'uttrykk',
  glosses: [{ type: 'direct', naob_form: 'gripe dypt i pungen/lommene', slug: 'gripe', context: 'overført', gloss: 'bruke mye penger' }] } };

async function captured(run: (calls: string[]) => Promise<unknown>): Promise<string> {
  const originalFetch = globalThis.fetch, originalDeno = (globalThis as any).Deno;
  const calls: string[] = [];
  (globalThis as any).Deno = { env: { get: () => 'test' } };
  globalThis.fetch = (async (_url: any, init: any) => { calls.push(String(init?.body ?? ''));
    return new Response(JSON.stringify({ status: 'completed', output: [{ content: [{ type: 'output_text', text: '{"items":[]}' }] }],
      candidates: [{ content: { parts: [{ text: '[]' }] } }] })); }) as any;
  try { await run(calls).catch(() => null); } finally { globalThis.fetch = originalFetch; (globalThis as any).Deno = originalDeno; }
  return calls.join('\n');
}

test('the expression reviewer is told to judge the completeness of the Norwegian example and the Ukrainian grammar', async () => {
  const input = { ref: 0, lemma: row.lemma, pos: 'expression', context: expressionContext(row), missing: ['example'],
    answer: { example_nb: 'Det mang en god dag siden sist vi så hverandre.', example_translation_ua: 'Минуло багато часу.' } };
  const body = await captured(() => reviewExpressions([input as any]));
  assert.ok(body.includes('C-1203-02'), 'rule missing in the request');
  assert.ok(body.includes('complete, grammatical Norwegian sentence'));
  assert.ok(body.includes('Det mang en god dag siden sist'), 'the saved wrong example is named in the rule');
});

test('the card reviewer is told the dictionary form and the agreement for an adjective translation', async () => {
  const input = { ref: 1, lemma: 'romslig', pos: 'adjective', missing: ['translation_ua', 'translation_en', 'example'],
    context: JSON.stringify({ pos: 'adjective', lemma: 'romslig', examples: ['romslige klær', 'ha et romslig syn på tingene'], article_id: '48851',
      dictionary: 'bm', definitions: ['rommelig, vid', 'fleksibel, vidsynt, tolerant'], translation_constraints: [] }),
    answer: { ref: 1, lemma: 'romslig', example_nb: 'romslige klær', translation_en: ['spacious'], translation_ua: ['просторій'],
      example_translation_ua: 'просторій одяг' } };
  const body = await captured(() => reviewGenerated([input as any]));
  assert.ok(body.includes('C-1203-02 FORM OF THE UKRAINIAN TEXT'), 'rule missing in the request');
  assert.ok(body.includes('masculine nominative'));
});
