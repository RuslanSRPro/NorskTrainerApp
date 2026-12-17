// C-1207-10 (decided 08.12.2026): blind review of a requested translation; waiting for a continuation is not a failed
// attempt; a semantic G7 refusal is kept for exactly one proposal and basis.
//   node --experimental-transform-types --test supabase/functions/tests/c1207-10-continuation-waits.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import test from 'node:test';
import assert from 'node:assert/strict';
import { reviewExpressions } from '../ai-enrichment-worker/expression-ai.ts';
import { reviewGenerated } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { reviewInputForModel, deferredDecision } from '../ai-enrichment-worker/review-risk.ts';
import { continuationStore } from '../ai-enrichment-worker/review-continuation.ts';
import { settleContinuations, rememberedRefusal, resumeContinuation, isSemanticRefusal } from '../ai-enrichment-worker/review-continuation-flow.ts';
import { continuationWaitOf, CONTINUATION_WAIT_LIMIT } from '../_shared/d10-enrichment-residue-policy.ts';

const T = ['translation_ua', 'translation_en'];
const ctxOf = (lemma: string, extra: Record<string, unknown> = {}) => JSON.stringify({ basis: 'expression', pos: 'expression', lemma,
  definitions: ['x'], sources: [{ provider: 'NAOB', slug: 'x_1' }], ...extra });
async function capturePrompts(run: () => Promise<void>, items: any[] = []) {
  const prompts: string[] = [];
  const fetch0 = globalThis.fetch, deno0 = (globalThis as any).Deno;
  (globalThis as any).Deno = { env: { get: () => 'k' } };
  globalThis.fetch = (async (_u: unknown, init: any) => {
    const body = JSON.parse(init.body);
    const prompt = body.input ?? body.contents?.[0]?.parts?.[0]?.text ?? '';
    prompts.push(prompt);
    const text = JSON.stringify(body.contents ? items : { items });
    return new Response(JSON.stringify(body.contents ? { candidates: [{ finishReason: 'STOP', content: { parts: [{ text }] } }] }
      : { status: 'completed', output: [{ content: [{ type: 'output_text', text }] }] }));
  }) as any;
  try { await run(); } finally { globalThis.fetch = fetch0; (globalThis as any).Deno = deno0; }
  return prompts;
}
const dataOf = (prompt: string) => JSON.parse(prompt.slice(prompt.lastIndexOf('[{"ref"')));

test('blind: a requested kept translation reaches the model without marks of origin; the basis, senses and equivalents stay', () => {
  const input = { ref: 0, missing: [...T, 'example'], answer: { lemma: 'ha godt av', kept_translation: true, kept_example: true,
    duplicate_content_origin: 'x', sense_refs: ['s1', 's2'], translation_ua: ['a', 'b'], translation_en: ['c', 'd'], example_nb: 'e' } };
  const out = reviewInputForModel(input);
  assert.deepEqual(Object.keys(out.answer).sort(), ['example_nb', 'lemma', 'sense_refs', 'translation_en', 'translation_ua']);
  assert.equal(input.answer.kept_translation, true);   // the code keeps its mark
  const exampleOnly = { ref: 1, missing: ['example'], answer: { kept_translation: true, translation_ua: ['a'] } };
  assert.equal(reviewInputForModel(exampleOnly), exampleOnly);   // example-only: the KEPT rule needs the mark
});

test('blind, mixed batch: the KEPT rule of an example-only item does not reach the G7 item next to it', async () => {
  const g7 = { ref: 0, lemma: 'gå som på egg', pos: 'expression', missing: T, context: ctxOf('gå som på egg'),
    answer: { lemma: 'gå som på egg', kept_translation: true, translation_ua: ['діяти дуже обережно'], translation_en: ['tread carefully'] } };
  const exampleOnly = { ref: 1, lemma: 'være blå for', pos: 'expression', missing: ['example'], context: ctxOf('være blå for'),
    answer: { lemma: 'være blå for', kept_translation: true, translation_ua: ['марно намагатися'], translation_en: ['try in vain'],
      example_nb: 'Han var blå for å få hjelp.', example_translation_ua: 'Він марно намагався отримати допомогу.',
      example_highlights_nb: ['var blå for'], example_highlights_uk: ['марно намагався'] } };
  // one batch (as the word review, or an expression review without the risk split): the rule text is there for the
  // example-only item, the G7 item carries no mark it could apply to
  const prompts = await capturePrompts(async () => { await leased(reviewExpressions)([g7, exampleOnly] as any, undefined, undefined, undefined, { riskReview: false }).catch(() => null); });
  assert.equal(prompts.length, 1);
  assert.match(prompts[0], /KEPT TRANSLATION/);
  const sent = dataOf(prompts[0]);
  assert.equal(sent.find((x: any) => x.ref === 0).answer.kept_translation, undefined);
  assert.equal(sent.find((x: any) => x.ref === 1).answer.kept_translation, true);
  // with the risk split (pipeline): the G7 item is reviewed alone (high) - without the mark and without the KEPT rule
  const split = await capturePrompts(async () => { await leased(reviewExpressions)([g7, exampleOnly] as any).catch(() => null); });
  const g7Prompt = split.find(x => x.includes('"lemma":"gå som på egg"') && !x.includes('"lemma":"være blå for"'))!;
  assert.ok(g7Prompt); assert.doesNotMatch(g7Prompt, /KEPT TRANSLATION \(C-1123-35\)/); assert.doesNotMatch(g7Prompt, /"kept_translation":true/);
});

test('blind: a kept word translation re-checked (G7) reaches the word reviewer without the mark', async () => {
  const input = { ref: 0, lemma: 'romslig', pos: 'adjective', missing: ['translation_ua'],
    context: JSON.stringify({ dictionary: 'bm', article_id: '1', lemma: 'romslig', pos: 'adjective', definitions: ['som har god plass'] }),
    answer: { translation_ua: ['просторий'], kept_translation: true } };
  for (const provider of ['gemini', 'openai'] as const) {
    const prompts = await capturePrompts(async () => { await reviewGenerated([input] as any, undefined, undefined, provider).catch(() => null); });
    assert.equal(prompts.length, 1, provider);
    assert.doesNotMatch(prompts[0], /"kept_translation":true/, provider);
    assert.doesNotMatch(prompts[0], /KEPT TRANSLATION \(C-1123-35\)/, provider);
  }
});

test('waits: budget counts; a second attempt left for the next call is a paid attempt, no wait (C-1215-03); claimed waits for the claim and is counted (M310: a closed continuation answers claimed too and never frees); a review timeout is counted elsewhere', () => {
  const err = (e: string) => JSON.stringify({ kind: 'expression', id: 'e-1', error: e });
  assert.deepEqual(continuationWaitOf([err(deferredDecision('budget', 'too little time left'))]), { kind: 'budget', counts: true, retryAfter: 30 });
  assert.deepEqual(continuationWaitOf([err('AI_RETRY_NEXT_CALL: the second attempt is left for the next call (time budget of this call, temporarily unavailable)')]), null);
  assert.deepEqual(continuationWaitOf([err(deferredDecision('claimed', 'another call is reviewing this proposal; retry_after_s=95'))]),
    { kind: 'claimed', counts: true, retryAfter: 100 });
  assert.deepEqual(continuationWaitOf([err(deferredDecision('timeout', '30000 ms'))]), { kind: 'timeout', counts: false, retryAfter: 30 });
  // ordinary policy: a model error, a continuation the database could not keep, another error, nothing matched
  assert.equal(continuationWaitOf([err(deferredDecision('error', 'EXPRESSION_OPENAI_HTTP_500'))]), null);
  assert.equal(continuationWaitOf([err(`${deferredDecision('budget')} [continuation not kept: database down]`)]), null);
  assert.equal(continuationWaitOf([err(deferredDecision('budget')), err('batch_call_failed: x')]), null);
  assert.equal(continuationWaitOf([]), null);
  assert.equal(CONTINUATION_WAIT_LIMIT, 8);
});

// ---- G7 refusal memory on an in-memory model of the SQL functions (20261208170000) ----
function fakeDb() {
  const rows: any[] = [];
  const live = (r: any) => r.status === 'open' || r.status === 'reviewed';
  const free = (r: any, t: string) => !r.claimed_until || r.claimed_until <= Date.now() || r.claim_token === t;
  const view = (r: any, claimed: boolean) => ({ ...r, claimed, claimed_until: r.claimed_until ? new Date(r.claimed_until).toISOString() : null });
  const rpc = async (name: string, a: any) => {
    const r = rows.find(x => x.id === a.p_id);
    switch (name) {
      case 'd10_ai_review_continuation_reuse_v1': return { data: null, error: null };   // C-1215-03
      case 'd10_ai_review_continuation_find_v1': { const x = rows.filter(y => y.prefix_key === a.p_prefix_key && live(y)).at(-1); return { data: x ? view(x, !!x.claimed_until && x.claimed_until > Date.now()) : null, error: null }; }
      case 'd10_ai_review_continuation_claim_v1': if (!r || !live(r) || !free(r, a.p_token)) return { data: false, error: null }; r.claim_token = a.p_token; r.claimed_until = Date.now() + a.p_ttl_s * 1000; return { data: true, error: null };
      case 'd10_ai_review_continuation_open_v1': { let x = rows.find(y => y.continuation_key === a.p_row.continuation_key); if (!x) { x = { id: `r${rows.length}`, status: 'open', timeout_count: 0, ...a.p_row }; rows.push(x); } const ok = live(x) && free(x, a.p_token); if (ok) { x.claim_token = a.p_token; x.claimed_until = Date.now() + a.p_ttl_s * 1000; } return { data: view(x, ok), error: null }; }
      case 'd10_ai_review_continuation_refused_v1': if (!r || !live(r) || r.claim_token !== a.p_token) return { data: false, error: null }; Object.assign(r, { status: 'closed', refusal_code: a.p_code, review_evidence: a.p_evidence, claim_token: null, claimed_until: null }); return { data: true, error: null };
      case 'd10_ai_review_continuation_refusal_v1': { const x = rows.filter(y => y.prefix_key === a.p_prefix_key && y.proposal_sha === a.p_proposal_sha && y.refusal_code).at(-1); return { data: x ? { refusal_code: x.refusal_code, review_evidence: x.review_evidence } : null, error: null }; }
      case 'd10_ai_review_continuation_release_v1': if (!r || r.claim_token !== a.p_token) return { data: -1, error: null }; r.claim_token = null; r.claimed_until = null; if (a.p_timed_out) r.timeout_count++; return { data: r.timeout_count, error: null };
      case 'd10_ai_review_continuation_close_v1': if (!r || !live(r)) return { data: false, error: null }; r.status = a.p_status; return { data: true, error: null };
      case 'd10_ai_review_continuation_reviewed_v1': if (!r || r.claim_token !== a.p_token) return { data: false, error: null }; r.status = 'reviewed'; r.review_evidence = a.p_evidence; return { data: true, error: null };
    }
    return { data: null, error: { message: 'unknown ' + name } };
  };
  return { rows, rpc };
}
const card = { jobId: 'job-1', kind: 'expression', id: 'e-1', lemma: 'fare feil', selectedContext: ctxOf('fare feil', { senses: [{ ref: 's1' }, { ref: 's2' }] }) };
const oldPair = { lemma: 'fare feil', kept_translation: true, translation_ua: ['відступити від істинної віри'], translation_en: ['stray from the true faith'] };
const settleG7 = (store: any, token: string, decision: string | null, proposal = oldPair, errors: any[] = []) =>
  settleContinuations(store, token, [{ ref: 0, candidate: card, path: 'g7', missing: T, proposal, risky: true, decision,
    refusalEvidence: { reason: 'the old translation renders another sense' } }], errors);

test('G7: a semantic refusal is kept for exactly this proposal and basis - the next call does not review the old translation again', async () => {
  const db = fakeDb(); const store = continuationStore(db.rpc);
  await settleG7(store, 'c1', 'AI_POS_SENSE_REVIEW_REJECTED');
  const kept = await rememberedRefusal(store, card, T, oldPair);
  assert.deepEqual(kept, { code: 'AI_POS_SENSE_REVIEW_REJECTED', evidence: { reason: 'the old translation renders another sense' } });
  assert.equal(await rememberedRefusal(store, card, T, { ...oldPair, translation_ua: ['інший'] }), null);   // another proposal
  assert.equal(await rememberedRefusal(store, { ...card, selectedContext: ctxOf('fare feil') }, T, oldPair), null);   // another basis
  assert.equal(await rememberedRefusal(store, card, ['translation_ua'], oldPair), null);   // other fields
});

test('G7: a protocol error, a timeout or a lack of time never becomes a kept refusal', async () => {
  for (const decision of ['AI_REVIEW_PROTOCOL_ERROR: verdict_missing', deferredDecision('timeout', '30000 ms'), deferredDecision('budget')]) {
    const db = fakeDb(); const store = continuationStore(db.rpc);
    await settleG7(store, 'c1', decision);
    assert.equal(await rememberedRefusal(store, card, T, oldPair), null, decision);
    assert.equal(isSemanticRefusal(decision), false);
  }
  assert.equal(isSemanticRefusal('AI_POS_SENSE_REVIEW_REJECTED'), true);
});

test('claimed: the waiting call is told how long the other claim still runs', async () => {
  const db = fakeDb(); const store = continuationStore(db.rpc);
  await settleContinuations(store, 'holder', [{ ref: 0, candidate: { ...card, generationRequests: [] }, path: 'generation', missing: T,
    proposal: { translation_ua: ['x'] }, risky: true, decision: deferredDecision('budget') }], []);
  db.rows[0].claim_token = 'other'; db.rows[0].claimed_until = Date.now() + 90_000;
  const r = await resumeContinuation(store, 'me', card, 'generation', T);
  const wait = continuationWaitOf([JSON.stringify({ error: r.skip })]);
  assert.equal(wait!.kind, 'claimed'); assert.equal(wait!.counts, true); assert.ok(wait!.retryAfter >= 90 && wait!.retryAfter <= 96);
});
