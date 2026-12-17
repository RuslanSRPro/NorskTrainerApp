// C-1206-07 (decided 06.12.2026): refusal diagnostics and the route guard.
//   node --experimental-transform-types --test supabase/functions/tests/c1206-07-refusal-diagnostics.test.mts
// History reproduced by queries 992 / 994:
//  - hakke i stykker 26.11: empty generation recorded as AI_SINGLE_TRANSLATION_REQUIRED, nothing kept of the request;
//  - fare feil 22.11: every review flag true, reason empty, refused as AI_POS_SENSE_REVIEW_REJECTED (a double verdict is
//    the likely cause - a hypothesis, the answer was not kept);
//  - dra inn / holde seg inne: expression items promoted as word cards past every chain (SQL behaviour test:
//    analysis-matrix/tools/c1206-07-route-test; the static check here is only an extra signal).
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';

(globalThis as any).Deno ??= { env: { get: (k: string) => (k === 'OPENAI_API_KEY' ? 'test-key' : undefined) } };
const { reviewExpressions, expressionReviewDecision } = await import('../ai-enrichment-worker/expression-ai.ts');
const { reviewDecisions, senseDiagnosticLine } = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const { AI_REVIEW_PROTOCOL_ERROR, reviewProtocolError } = await import('../ai-enrichment-worker/review-protocol.ts');
const { generationRequestRecord } = await import('../ai-enrichment-worker/generation-request.ts');
const { retireReasonOf, G7_DOUBLE_REFUSAL } = await import('../ai-enrichment-worker/retire-policy.ts');
const { aiReviewOutcome, boundedErrorText, withoutGenerationRequests } = await import('../_shared/ai-review-outcome.ts');
const { ENRICHMENT_REVIEW_CODES, ENRICHMENT_REVIEW_PATTERN, GATE_REVIEW_CODES } = await import('../_shared/d10-review-decisions.ts');
const { REVIEW_REASONS } = await import('../../../constants/reviewReasons.ts');

const realFetch = globalThis.fetch;
function stubReview(items: unknown[]) {
  globalThis.fetch = (async () => new Response(JSON.stringify({ status: 'completed',
    output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items }) }] }] }), { status: 200 })) as any;
}
test.after(() => { globalThis.fetch = realFetch; });

const context = (lemma: string) => JSON.stringify({ lemma, pos: 'expression', basis: 'expression', definitions: [],
  senses: [], examples: [], no_definition: true });
const input = (lemma: string, answer: unknown, missing = ['translation_ua', 'translation_en']) =>
  ({ ref: 0, lemma, pos: 'expression', context: context(lemma), missing, answer }) as any;
async function review(inp: any) {
  const rejected: any[] = []; const accepted: any[] = [];
  const decisions = await leased(reviewExpressions)([inp], (_r: number, ev: any) => accepted.push(ev), (_r: number, ev: any) => rejected.push(ev));
  return { decision: decisions.get(inp.ref), evidence: rejected[0] ?? accepted[0] ?? null };
}

// ---------- test 2: empty generation ----------
test('T2 hakke i stykker shape: empty generation -> AI_NO_TRANSLATION_RETURNED, no review call', async () => {
  globalThis.fetch = (async () => { throw new Error('review must not be called'); }) as any;
  const { decision, evidence } = await review(input('hakke i stykker', { translation_ua: null, translation_en: null }));
  assert.equal(decision, 'AI_NO_TRANSLATION_RETURNED');
  assert.match(senseDiagnosticLine('AI_NO_TRANSLATION_RETURNED', evidence.sense_diagnostic), /^AI_NO_TRANSLATION_RETURNED \(no translation returned/);
});

test('T2 the request really sent is recorded as sent, with provider, model, attempt and rule version', () => {
  const sent = { ref: 0, lemma: 'hakke i stykker', missing: ['translation_ua'], authoritative_dictionary_context: context('hakke i stykker') };
  const r = generationRequestRecord({ attempt: 0, provider: 'gemini', model: 'gemini-x', policyVersion: 'q1', request: sent });
  assert.deepEqual(r.request, sent);
  assert.equal(r.truncated, false); assert.equal(r.provider, 'gemini'); assert.equal(r.model, 'gemini-x');
  assert.equal(r.attempt, 0); assert.equal(r.policy_version, 'q1');
  assert.equal(r.request_chars, JSON.stringify(sent).length);
  assert.ok(!JSON.stringify(r).toLowerCase().includes('authorization'));
});

test('T2 a request over the limit is kept as its beginning with an explicit truncation mark', () => {
  const big = { ref: 0, lemma: 'x', authoritative_dictionary_context: 'd'.repeat(500) };
  const r = generationRequestRecord({ attempt: 1, provider: 'openai', model: 'm', request: big }, 100);
  assert.equal(r.truncated, true); assert.equal(r.request, null);
  assert.equal(r.request_text?.length, 100); assert.equal(r.kept_chars, 100);
  assert.equal(r.request_chars, JSON.stringify(big).length);
});

test('T2 the journal evidence keeps the generation requests even without a sense diagnostic; the error text does not', () => {
  const req = generationRequestRecord({ attempt: 0, provider: 'gemini', model: 'g', request: { lemma: 'fare feil' } });
  const entry = { id: 'e1', error: 'AI_POS_SENSE_REVIEW_REJECTED', review_reason: 'calque', review_checks: { meaning_uk: false },
    generation_requests: [req] };
  const out: any = aiReviewOutcome([entry]);
  assert.equal(out.ai_review.error, 'AI_POS_SENSE_REVIEW_REJECTED');
  assert.deepEqual(out.ai_review.generation_requests, [req]);
  assert.deepEqual(out.ai_review.review_checks, { meaning_uk: false });
  assert.equal(JSON.stringify(withoutGenerationRequests([entry])).includes('generation_requests'), false);
  assert.equal(JSON.stringify(withoutGenerationRequests({ errors: [entry] })).includes('generation_requests'), false);
  assert.deepEqual(aiReviewOutcome('not JSON'), {});
  assert.deepEqual(aiReviewOutcome([{ id: 'x', error: 'batch_call_failed: timeout' }]), {});
});

test('T2 an error text over 2000 characters says that it was cut', () => {
  assert.equal(boundedErrorText('short'), 'short');
  const cut = boundedErrorText('x'.repeat(5000));
  assert.equal(cut.length, 2000);
  assert.match(cut, /…\[truncated: 5000 chars\]$/);
});

// ---------- test 3: a positive verdict refused by an additional check ----------
const lemma = 'fare feil';
const answer = { translation_ua: ['помилитися'], translation_en: ['go wrong'] };
const positive = { ref: 0, lemma, meaning_uk: true, meaning_en: true, natural_uk: true, example_sense: true,
  example_translation: true, target_realized: true, form_supported: true, highlights: true,
  reason: '', translation_reason: '', example_reason: '',
  uk_scope_supported: true, en_scope_supported: true, uk_well_formed: true, same_selected_sense: true, quality_reason: '', translation_pairs:[{index:0,sense_ref:'',uk_supported:true,uk_well_formed:true,en_supported:true,same_sense:true,reason:''}] /* C-1207-06: the reviewer's pair verdict */ };

test('T3 control: one positive verdict with an empty reason is accepted (reason recorded, not empty)', async () => {
  stubReview([positive]);
  const { decision, evidence } = await review(input(lemma, answer));
  assert.equal(decision, null);
  assert.ok(String(evidence.reason).trim().length > 0);
});

test('T3 the code quality rule refuses a positive model verdict: semantic code kept, failed criteria in the reason', async () => {
  stubReview([{ ...positive, uk_well_formed: false, quality_reason: 'calque' }]);
  const { decision, evidence } = await review(input(lemma, answer));
  assert.equal(decision, 'AI_POS_SENSE_REVIEW_REJECTED');
  assert.match(evidence.reason, /^TRANSLATION_QUALITY_FAILED: uk_well_formed — calque/);
});

for (const [name, items, detail] of [
  ['no verdict', [], /^AI_REVIEW_PROTOCOL_ERROR: verdict_missing/],
  ['two positive verdicts for one item (fare feil hypothesis)', [positive, positive], /^AI_REVIEW_PROTOCOL_ERROR: verdict_duplicate: .*2 verdicts/],
  ['a verdict naming another lemma', [{ ...positive, lemma: 'fare' }], /^AI_REVIEW_PROTOCOL_ERROR: verdict_lemma_mismatch: expected "fare feil", the verdict names "fare"/],
] as const) {
  test(`T3 ${name}: protocol error with its exact detail, not a semantic refusal`, async () => {
    stubReview(items as unknown[]);
    const { decision, evidence } = await review(input(lemma, answer));
    assert.equal(decision, AI_REVIEW_PROTOCOL_ERROR);
    assert.match(evidence.reason, detail as RegExp);
  });
}

test('T3 a real reviewer refusal keeps its code and its own reason', async () => {
  stubReview([{ ...positive, meaning_uk: false, reason: 'wrong sense', translation_reason: 'Ukrainian names another sense' }]);
  const { decision, evidence } = await review(input(lemma, answer));
  assert.equal(decision, 'AI_POS_SENSE_REVIEW_REJECTED');
  assert.match(evidence.reason, /wrong sense — Ukrainian names another sense/);
});

test('T3 words: no verdict, two verdicts, another lemma or part of speech -> protocol error; a real refusal is semantic', () => {
  const ctx = JSON.stringify({ lemma: 'hus', pos: 'noun', definitions: ['bygning'] });
  const w = { ref: 0, lemma: 'hus', pos: 'noun', context: ctx, missing: ['translation_ua'], answer: { translation_ua: ['будинок'] } } as any;
  const row = { ref: 0, lemma: 'hus', pos: 'noun', translation_supported: true, example_supported: true, target_realized: true,
    form_supported: true, language_pair_supported: true, supported: true, reason: '' };
  assert.equal(reviewDecisions([w], [row]).get(0), null);
  assert.equal(reviewDecisions([w], []).get(0), AI_REVIEW_PROTOCOL_ERROR);
  assert.equal(reviewDecisions([w], [row, row]).get(0), AI_REVIEW_PROTOCOL_ERROR);
  assert.equal(reviewDecisions([w], [{ ...row, lemma: 'huse' }]).get(0), AI_REVIEW_PROTOCOL_ERROR);
  assert.equal(reviewDecisions([w], [{ ...row, pos: 'verb' }]).get(0), AI_REVIEW_PROTOCOL_ERROR);
  assert.equal(reviewDecisions([w], [{ ...row, translation_supported: false, reason: 'wrong' }]).get(0), 'AI_POS_SENSE_REVIEW_REJECTED');
  assert.match(String(reviewProtocolError([{ ...row, pos: 'verb' }], w, { checkPos: true })), /^verdict_pos_mismatch/);
});

test('T3 a protocol error: one shared retry, a decision about one card, never evidence to retire old content', () => {
  const src = readFileSync(new URL('../ai-enrichment-worker/index.ts', import.meta.url), 'utf8');
  const retry = src.slice(src.indexOf('const REVIEW_RETRY_REASONS'), src.indexOf(']);', src.indexOf('const REVIEW_RETRY_REASONS')));
  assert.ok(retry.includes('AI_REVIEW_PROTOCOL_ERROR'), 'in the existing single-retry list (no own cycle)');
  assert.equal((src.match(/AI_REVIEW_PROTOCOL_ERROR/g) ?? []).length >= 2, true);
  assert.ok(ENRICHMENT_REVIEW_CODES.includes('AI_REVIEW_PROTOCOL_ERROR'));
  assert.ok(ENRICHMENT_REVIEW_PATTERN.test('AI_REVIEW_PROTOCOL_ERROR: verdict_duplicate'));
  const g7 = { kind: 'lexeme', g7Old: { rows: [], reason: 'x', code: 'AI_POS_SENSE_REVIEW_REJECTED' } };
  assert.equal(retireReasonOf(g7, 'AI_POS_SENSE_REVIEW_REJECTED'), G7_DOUBLE_REFUSAL, 'two real refusals retire (unchanged)');
  assert.equal(retireReasonOf(g7, AI_REVIEW_PROTOCOL_ERROR), null, 'a protocol error never retires');
  assert.equal(retireReasonOf({ ...g7, g7Old: { ...g7.g7Old, code: AI_REVIEW_PROTOCOL_ERROR } }, 'AI_POS_SENSE_REVIEW_REJECTED'), null);
});

test('T3 the problem list names both new reasons (app texts)', () => {
  for (const code of ['ai_review_protocol_error', 'AI_REVIEW_PROTOCOL_ERROR', 'expression_route_missing', 'EXPRESSION_ROUTE_MISSING']) {
    assert.ok(REVIEW_REASONS[code]?.ua && REVIEW_REASONS[code]?.en && REVIEW_REASONS[code]?.no, code);
  }
  assert.ok(GATE_REVIEW_CODES.has('EXPRESSION_ROUTE_MISSING'), 'listed per word, never a job failure');
});

// ---------- test 1: route guard (extra static signal; the behaviour test is SQL) ----------
test('T1 extra signal: the binding condition equals the rank 4-5 conditions of the word path; the guard is in place', () => {
  const dir = new URL('../../migrations/', import.meta.url);
  const file = readdirSync(dir).filter((f) => f.includes('c1206_07')).sort().pop();
  assert.ok(file, 'C-1206-07 migration present');
  const sql = readFileSync(new URL(file!, dir), 'utf8');
  const promote = sql.slice(sql.indexOf('CREATE OR REPLACE FUNCTION public.promote_verification_results_for_job'));
  assert.ok(promote.includes("sc.registered_entry = true and\n          sc.evidence->>'original_quality' in ('registered_entry', 'structured_entry_match') then 5"));
  assert.ok(promote.includes("sc.whole_unit_match = true and\n          sc.evidence->>'original_quality' = 'structured_entry_match' then 4"));
  const bind = readFileSync(new URL('../../../analysis-matrix/db-live/functions/private.d10_bind_orphan_expression_items_v1.sql', import.meta.url), 'utf8');
  assert.ok(bind.includes("(sc.registered_entry = true AND sc.evidence ->> 'original_quality' IN ('registered_entry', 'structured_entry_match'))"));
  assert.ok(bind.includes("(sc.whole_unit_match = true AND sc.evidence ->> 'original_quality' = 'structured_entry_match')"));
  assert.equal((promote.match(/and rs\.match_type is distinct from 'expression'/g) ?? []).length, 2, 'word path and POS block');
  assert.ok(promote.includes("'admission_reason', 'EXPRESSION_ROUTE_MISSING'"));
  assert.ok(promote.includes('(select count(*) from route_missing_items)'));
});
