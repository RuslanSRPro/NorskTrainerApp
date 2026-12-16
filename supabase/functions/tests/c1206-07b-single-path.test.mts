// C-1206-07b (07.12.2026): the single-card path of ai-enrichment-worker (body lexeme_id / expression_id ->
// processSingleCandidate) keeps the same refusal diagnostic as the batch path: every generation request is recorded as
// sent, before its call; a final refusal carries the full entry (reason, checks, proposal, generation requests) and the
// HTTP answer returns it as errors[]. Before: no generation request, only the code in the thrown message.
//   node --experimental-transform-types --test supabase/functions/tests/c1206-07b-single-path.test.mts
// index.ts starts the HTTP server on import, so the path itself is checked by its source (every generation call
// recorded, the refusal thrown with the entry, the catch returns it); the builders are run for real.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

(globalThis as any).Deno ??= { env: { get: (k: string) => (k === 'GEMINI_MODEL' ? 'gemini-test' : undefined) } };
const { refusalEntry, AiRefusalError, recordGeneration } = await import('../ai-enrichment-worker/refusal-entry.ts');
const { aiReviewOutcome, withoutGenerationRequests } = await import('../_shared/ai-review-outcome.ts');

const src = readFileSync(new URL('../ai-enrichment-worker/index.ts', import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const single = src.slice(src.indexOf('async function processSingleCandidate('), src.indexOf('\nserve(sourceHandler('));

test('single path: every generation call is recorded before it is sent', () => {
  assert.ok(single.length > 1000, 'processSingleCandidate found');
  const calls = [...single.matchAll(/(callGeminiSingle|generateExpressions|generateWordsOpenAI)\(/g)];
  assert.ok(calls.length >= 4, `generation calls found: ${calls.length}`);
  for (const call of calls) {
    const before = single.slice(Math.max(0, call.index! - 700), call.index!);
    assert.match(before, /recordGeneration\(candidate, \d, /, `no recordGeneration before ${call[1]} at ${call.index}`);
  }
  assert.ok(single.includes('candidate.generationRequests = [];'), 'a fresh list per single call');
});

test('single path: the final refusal throws the full entry; the HTTP catch returns it as errors[]', () => {
  assert.ok(single.includes('throw new AiRefusalError('));
  assert.ok(single.includes('refusalEntry(candidate, code, { labelBlock, approvedExample: fixedExample ?? null })'));
  assert.equal(/throw new Error\(\(decisions\.get\(0\)/.test(single), false, 'the old bare-code throw is gone');
  assert.ok(src.includes('...(err instanceof AiRefusalError ? { errors: [err.entry] } : {})'));
  // the batch path uses the same builder
  // C-1216-18: the batch refusal is one function; its verdict is the review of this very item
  assert.ok(src.includes("errors.push(refusalEntry(p.candidate, verdict ?? 'AI_IDENTITY_MISSING',"));
  assert.ok(src.includes('const rejection = reviews.get(idx);') && src.includes('await recordRefused(p, rejection, attempt + 1);'));
});

test('single path builders: requests as sent (provider, model, attempt) and an entry identical in shape to the batch one', () => {
  const candidate: any = { id: 'c1', kind: 'expression', generationRequests: [] };
  const first = { lemma: 'fare feil', missing: ['translation_ua'], authoritative_dictionary_context: '{"lemma":"fare feil"}' };
  recordGeneration(candidate, 0, first, false);
  const retry = { ref: 0, lemma: 'fare feil', missing: ['translation_ua'], previous_rejection: 'AI_REVIEW_PROTOCOL_ERROR: verdict_duplicate' };
  recordGeneration(candidate, 1, retry, true);
  assert.deepEqual(candidate.generationRequests.map((r: any) => [r.attempt, r.provider, r.model]),
    [[0, 'gemini', 'gemini-test'], [1, 'openai', 'gpt-6-luna']]);
  assert.deepEqual(candidate.generationRequests[1].request, retry);
  candidate.qualityDiagnostic = { reason: 'AI_REVIEW_PROTOCOL_ERROR: verdict_duplicate: the review returned 2 verdicts for one item',
    checks: { meaning_uk: true }, approved_proposal: { answer: { translation_ua: ['помилитися'], translation_en: ['go wrong'] } } };
  const entry = refusalEntry(candidate, 'AI_REVIEW_PROTOCOL_ERROR', { labelBlock: null, approvedExample: null });
  assert.deepEqual(Object.keys(entry), ['id', 'error', 'review_reason', 'review_checks', 'approved_example', 'proposed', 'generation_requests']);
  assert.match(String(entry.review_reason), /verdict_duplicate/);
  const err = new AiRefusalError('AI_REVIEW_PROTOCOL_ERROR', entry);
  assert.equal(err.message, 'AI_REVIEW_PROTOCOL_ERROR');
  // what the job journal keeps from such an answer: evidence with the requests, error text without them
  const out: any = aiReviewOutcome([err.entry]);
  assert.equal(out.ai_review.generation_requests.length, 2);
  assert.equal(JSON.stringify(withoutGenerationRequests([err.entry])).includes('generation_requests'), false);
});

test('single path builders: a refusal without a diagnostic still carries the requests', () => {
  const candidate: any = { id: 'c2', kind: 'lexeme' };
  recordGeneration(candidate, 0, { lemma: 'hus' }, false);
  const entry: any = refusalEntry(candidate, 'AI_NO_TRANSLATION_RETURNED');
  assert.equal(entry.error, 'AI_NO_TRANSLATION_RETURNED');
  assert.equal(entry.generation_requests.length, 1);
});
