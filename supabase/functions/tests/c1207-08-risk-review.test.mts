// C-1207-08 (decided 08.12.2026): effort high only for the three risky expression groups, inside the time budget of the
// outer call, with the review continuation kept by the caller.
//   node --experimental-transform-types --test supabase/functions/tests/c1207-08-risk-review.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import test from 'node:test';
import assert from 'node:assert/strict';
import { reviewExpressions } from '../ai-enrichment-worker/expression-ai.ts';
import { expressionReviewRisk, reviewDeferral, riskReviewWindow, runLimited, deferredDecision, CALL_REVIEW_BUDGET_MS,
  RISK_REVIEW_MIN_START_MS } from '../ai-enrichment-worker/review-risk.ts';
import { continuationStore, continuationIdentity, afterDeferral, rowIntact, proposalSha, canonicalJson,
  CONTINUATION_TIMEOUT_LIMIT } from '../ai-enrichment-worker/review-continuation.ts';
import { isResidueRetryable } from '../_shared/d10-enrichment-residue-policy.ts';
import { resumeContinuation, settleContinuations } from '../ai-enrichment-worker/review-continuation-flow.ts';

const T = ['translation_ua', 'translation_en'];
const ctx = (extra: Record<string, unknown> = {}) => JSON.stringify({ basis: 'expression', pos: 'expression', definitions: ['x'],
  sources: [{ provider: 'NAOB', slug: 'x_1' }], ...extra });
const twoSenses = { senses: [{ ref: 's1', definition: 'ha nytte av' }, { ref: 's2', definition: 'være til pass for' }], sense_choice_required: true };
const mk = (ref: number, lemma: string, extra: Record<string, unknown> = {}, answer: any = {}, missing = T) =>
  ({ ref, lemma, pos: 'expression', missing, context: ctx({ lemma, ...extra }),
     answer: { lemma, translation_ua: ['переклад'], translation_en: ['translation'], ...answer } });
const pair = (index: number, ok = true) => ({ index, sense_ref: '', uk_supported: ok, uk_well_formed: ok, en_supported: ok, same_sense: ok, reason: ok ? '' : 'bad' });
const verdict = (ref: number, lemma: string, pairs = [pair(0)]) => ({ ref, lemma, meaning_uk: true, meaning_en: true, natural_uk: true,
  example_sense: true, example_translation: true, target_realized: true, form_supported: true, highlights: true, highlights_nb: true,
  highlights_uk: true, reason: '', translation_reason: '', example_reason: '', uk_scope_supported: true, en_scope_supported: true,
  uk_well_formed: true, same_selected_sense: true, quality_reason: '', translation_pairs: pairs });

// fake OpenAI: answers every item named in the prompt; delay / failure per lemma; records effort and concurrency
async function withModel(opts: { verdicts: any[]; delayMs?: Record<string, number>; fail?: Record<string, 'timeout' | 'http'> },
  run: (log: { calls: any[]; maxConcurrent: number }) => Promise<void>) {
  const log = { calls: [] as any[], maxConcurrent: 0 };
  let active = 0;
  const fetch0 = globalThis.fetch, deno0 = (globalThis as any).Deno;
  (globalThis as any).Deno = { env: { get: () => 'test-key' } };
  globalThis.fetch = (async (_url: unknown, init: any) => {
    const body = JSON.parse(String(init?.body));
    const items = opts.verdicts.filter(v => body.input.includes(`"lemma":"${v.lemma}"`));
    log.calls.push({ effort: body.reasoning?.effort, lemmas: items.map(v => v.lemma) });
    active++; log.maxConcurrent = Math.max(log.maxConcurrent, active);
    try {
      const delay = Math.max(0, ...items.map(v => opts.delayMs?.[v.lemma] ?? 0));
      if (delay) await new Promise(r => setTimeout(r, delay));
      const failure = items.map(v => opts.fail?.[v.lemma]).find(Boolean);
      if (failure === 'timeout') { const e = new Error('The signal has been aborted'); e.name = 'TimeoutError'; throw e; }
      if (failure === 'http') return new Response('{}', { status: 500 });
      return new Response(JSON.stringify({ status: 'completed', usage: {}, output: [{ content: [{ type: 'output_text',
        text: JSON.stringify({ items }) }] }] }));
    } finally { active--; }
  }) as typeof fetch;
  try { await run(log); } finally { globalThis.fetch = fetch0; (globalThis as any).Deno = deno0; }
}

test('risk groups: several senses, no definition, a re-checked kept translation; example-only and ordinary are not risky', () => {
  assert.equal(expressionReviewRisk(mk(0, 'ha godt av', twoSenses)), 'multi_sense');
  assert.equal(expressionReviewRisk(mk(0, 'fint skal det være', { no_definition: true })), 'no_definition');
  assert.equal(expressionReviewRisk(mk(0, 'x', { unconfirmed_unit: true })), 'no_definition');
  assert.equal(expressionReviewRisk(mk(0, 'fare feil', {}, { kept_translation: true })), 'kept_recheck');
  assert.equal(expressionReviewRisk(mk(0, 'gå som på egg')), null);
  assert.equal(expressionReviewRisk(mk(0, 'ha godt av', twoSenses, {}, ['example'])), null);   // translation not requested
  assert.equal(expressionReviewRisk(mk(0, 'fare feil', {}, { kept_translation: true }, ['example'])), null);
});

test('risky items: one high call each, ordinary items one low call; evidence names effort, group and time', async () => {
  const inputs = [mk(0, 'ha godt av', twoSenses, { sense_refs: ['s1'] }), mk(1, 'gå som på egg'), mk(2, 'fare feil', {}, { kept_translation: true }), mk(3, 'være blå for')];
  const ev = new Map<number, any>();
  const verdicts = inputs.map(i => verdict(i.ref, i.lemma, i.ref === 0 ? [{ ...pair(0), sense_ref: 's1' }] : [pair(0)]));
  await withModel({ verdicts }, async (log) => {
    const d = await leased(reviewExpressions)(inputs as any, (r, e) => ev.set(r, e), (r, e) => ev.set(r, e), undefined, { deadlineAt: Date.now() + CALL_REVIEW_BUDGET_MS });
    assert.deepEqual([0, 1, 2, 3].map(r => d.get(r) ?? null), [null, null, null, null], JSON.stringify([...ev.values()].map(e => e.reason)));
    const low = log.calls.filter(c => c.effort === 'low'), high = log.calls.filter(c => c.effort === 'high');
    assert.equal(low.length, 1); assert.deepEqual(low[0].lemmas.sort(), ['gå som på egg', 'være blå for']);
    assert.equal(high.length, 2); assert.ok(high.every(c => c.lemmas.length === 1));
  });
  assert.equal(ev.get(0).effort, 'high'); assert.equal(ev.get(0).risk_group, 'multi_sense'); assert.equal(typeof ev.get(0).review_ms, 'number');
  assert.equal(ev.get(2).risk_group, 'kept_recheck'); assert.equal(ev.get(1).effort, 'low'); assert.equal(ev.get(1).risk_group, undefined);
});

test('parallel high calls are limited (maxParallel), every risky item still gets its verdict', async () => {
  const inputs = [0, 1, 2, 3, 4].map(i => mk(i, `uttrykk ${i}`, { no_definition: true }));
  await withModel({ verdicts: inputs.map(i => verdict(i.ref, i.lemma)), delayMs: Object.fromEntries(inputs.map(i => [i.lemma, 20])) }, async (log) => {
    const d = await leased(reviewExpressions)(inputs as any, undefined, undefined, undefined, { maxParallel: 2 });
    assert.equal(log.maxConcurrent, 2); assert.equal(log.calls.length, 5);
    assert.ok([...d.values()].every(v => v === null));
  });
});

test('budget exhausted before the call: no high request is sent (deferred, budget); the ordinary item is still reviewed', async () => {
  const inputs = [mk(0, 'ha godt av', twoSenses, { sense_refs: ['s1'] }), mk(1, 'gå som på egg')];
  let rejectedCalled = false;
  await withModel({ verdicts: inputs.map(i => verdict(i.ref, i.lemma)) }, async (log) => {
    const d = await leased(reviewExpressions)(inputs as any, undefined, () => { rejectedCalled = true; }, undefined,
      { deadlineAt: Date.now() + RISK_REVIEW_MIN_START_MS - 1000 });
    assert.equal(reviewDeferral(d.get(0)), 'budget'); assert.equal(d.get(1), null);
    assert.equal(log.calls.filter(c => c.effort === 'high').length, 0);
  });
  assert.equal(rejectedCalled, false);   // a deferral is never a refusal
  const w = riskReviewWindow(Date.now() + 25000, Date.now());
  assert.ok(w.start && w.timeoutMs <= 21000);   // the abort never passes the outer deadline minus the write margin
});

test('a short-window timeout (not counted) and a model error are deferred; a parallel success is kept', async () => {
  const inputs = [mk(0, 'fint skal det være', { no_definition: true }), mk(1, 'fare feil', {}, { kept_translation: true }), mk(2, 'x', { no_definition: true })];
  const accepted: number[] = [];
  await withModel({ verdicts: inputs.map(i => verdict(i.ref, i.lemma)), fail: { 'fint skal det være': 'timeout', x: 'http' } }, async () => {
    const d = await leased(reviewExpressions)(inputs as any, (r) => accepted.push(r), undefined, undefined, { deadlineAt: Date.now() + 30000 });
    assert.equal(reviewDeferral(d.get(0)), 'short_timeout'); assert.equal(d.get(1), null); assert.equal(reviewDeferral(d.get(2)), 'error');
  });
  assert.deepEqual(accepted, [1]);
});

test('kept: a requested kept translation is judged by pairs (no pair list -> refused); example-only kept needs no pairs', async () => {
  const requested = mk(0, 'fint skal det være', {}, { kept_translation: true });
  await withModel({ verdicts: [verdict(0, 'fint skal det være', [])] }, async () => {
    const d = await leased(reviewExpressions)([requested] as any);
    assert.match(String(d.get(0)), /^AI_REVIEW_PROTOCOL_ERROR$/);
  });
  let prompt = '';
  const exampleOnly = mk(0, 'fint skal det være', {}, { kept_translation: true, example_nb: 'De valgte suiten – fint skal det være.',
    example_translation_ua: 'Вони обрали люкс.', example_highlights_nb: ['fint skal det være'], example_highlights_uk: ['люкс'] }, ['example']);
  const fetch0 = globalThis.fetch, deno0 = (globalThis as any).Deno;
  (globalThis as any).Deno = { env: { get: () => 'k' } };
  globalThis.fetch = (async (_u: unknown, init: any) => { prompt = JSON.parse(init.body).input;
    return new Response(JSON.stringify({ status: 'completed', output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: [verdict(0, 'fint skal det være', [])] }) }] }] })); }) as any;
  try { await leased(reviewExpressions)([exampleOnly] as any); } finally { globalThis.fetch = fetch0; (globalThis as any).Deno = deno0; }
  assert.match(prompt, /missing alone decides what is judged/);
  assert.match(prompt, /only the example is requested/);
});

// ---- continuation: an in-memory model of the SQL functions (20261208140000) ----
function fakeDb() {
  const rows: any[] = []; let failNext = false; const now = () => Date.now();
  const live = (r: any) => r.status === 'open' || r.status === 'reviewed';
  const free = (r: any, t: string) => !r.claimed_until || r.claimed_until <= now() || r.claim_token === t;
  const view = (r: any, claimed: boolean) => ({ ...r, review_decision: null, claimed });
  const rpc = async (name: string, a: any) => {
    if (failNext) { failNext = false; return { data: null, error: { message: 'database down' } }; }
    switch (name) {
      case 'd10_ai_review_continuation_reuse_v1': return { data: null, error: null };   // C-1215-03
      case 'd10_ai_review_continuation_find_v1': {
        const r = rows.filter(r => r.prefix_key === a.p_prefix_key && live(r)).at(-1);
        return { data: r ? view(r, !!r.claimed_until && r.claimed_until > now()) : null, error: null };
      }
      case 'd10_ai_review_continuation_claim_v1': {
        const r = rows.find(r => r.id === a.p_id);
        if (!r || !live(r) || !free(r, a.p_token)) return { data: false, error: null };
        r.claim_token = a.p_token; r.claimed_until = now() + a.p_ttl_s * 1000; return { data: true, error: null };
      }
      case 'd10_ai_review_continuation_open_v1': {
        let r = rows.find(r => r.continuation_key === a.p_row.continuation_key);
        if (!r) { r = { id: `row${rows.length}`, status: 'open', timeout_count: 0, review_evidence: null, ...a.p_row }; rows.push(r); }
        const ok = live(r) && free(r, a.p_token);
        if (ok) { r.claim_token = a.p_token; r.claimed_until = now() + a.p_ttl_s * 1000; }
        return { data: view(r, ok), error: null };
      }
      case 'd10_ai_review_continuation_reviewed_v1': {
        const r = rows.find(r => r.id === a.p_id);
        if (!r || !live(r) || r.claim_token !== a.p_token) return { data: false, error: null };
        r.status = 'reviewed'; r.review_evidence = a.p_evidence; return { data: true, error: null };
      }
      case 'd10_ai_review_continuation_release_v1': {
        const r = rows.find(r => r.id === a.p_id);
        if (!r || !live(r) || r.claim_token !== a.p_token) return { data: -1, error: null };
        r.claim_token = null; r.claimed_until = null; if (a.p_timed_out) r.timeout_count++; return { data: r.timeout_count, error: null };
      }
      case 'd10_ai_review_continuation_refused_v1': {   // C-1207-11: a refusal of the generation path is kept like the G7 one
        const r = rows.find(r => r.id === a.p_id);
        if (!r || !live(r) || r.claim_token !== a.p_token) return { data: false, error: null };
        r.status = 'closed'; r.refusal_code = a.p_code; r.review_evidence = a.p_evidence; r.claim_token = null; r.claimed_until = null;
        return { data: true, error: null };
      }
      case 'd10_ai_review_continuation_close_v1': {
        const r = rows.find(r => r.id === a.p_id);
        if (!r || !live(r) || !(r.claim_token == null || r.claim_token === a.p_token || !r.claimed_until || r.claimed_until <= now())) return { data: false, error: null };
        r.status = a.p_status; r.claim_token = null; r.claimed_until = null; return { data: true, error: null };
      }
    }
    return { data: null, error: { message: 'unknown ' + name } };
  };
  return { rows, rpc, failOnce: () => { failNext = true; } };
}
const reviewer = { provider: 'openai', model: 'gpt-6-luna', effort: 'high' };
const ident = (context: string, missing = T) => continuationIdentity({ jobId: 'job-1', entityKind: 'expression', entityId: 'e-1',
  path: 'generation', context, missing, policy: 'd10_expression_quality_v4', reviewer });

test('continuation: two calls at once - the second does not get the claim and starts no parallel review', async () => {
  const db = fakeDb(); const store = continuationStore(db.rpc);
  const id = await ident(ctx(twoSenses));
  const a = await store.open(id, { proposal: { translation_ua: ['a'] }, context: ctx(twoSenses) }, 'tok-A');
  assert.equal(a.claimed, true);
  const found = await store.find(id);
  assert.equal(found!.claimed, true);
  assert.equal(await store.claim(found!.id, 'tok-B'), false);
  const b = await store.open(id, { proposal: { translation_ua: ['a'] }, context: ctx(twoSenses) }, 'tok-B');
  assert.equal(b.claimed, false); assert.equal(db.rows.length, 1);
});

test('continuation: a changed basis or missing is another identity; a changed proposal is another key; a tampered row is not intact', async () => {
  const a = await ident(ctx(twoSenses)), b = await ident(ctx({ ...twoSenses, definitions: ['changed'] })), c = await ident(ctx(twoSenses), ['translation_ua']);
  assert.notEqual(a.prefixKey, b.prefixKey); assert.notEqual(a.prefixKey, c.prefixKey);
  assert.equal(a.prefixKey, (await ident(JSON.stringify(JSON.parse(ctx(twoSenses))))).prefixKey);   // key order does not matter
  const db = fakeDb(); const store = continuationStore(db.rpc);
  await store.open(a, { proposal: { translation_ua: ['a'] }, context: ctx(twoSenses) }, 't');
  await store.open(a, { proposal: { translation_ua: ['b'] }, context: ctx(twoSenses) }, 't');
  assert.equal(db.rows.length, 2);   // the proposal fingerprint is part of the key
  const row = await store.find(a);
  assert.equal(await rowIntact(row), true);
  assert.equal(await rowIntact({ ...row!, proposal: { translation_ua: ['tampered'] } }), false);
  assert.equal(row!.proposal_sha, await proposalSha({ translation_ua: ['b'] }));
  assert.equal(canonicalJson({ b: 1, a: [2, { d: 1, c: 0 }] }), '{"a":[2,{"c":0,"d":1}],"b":1}');
});

test('continuation: a failed publish after the accepted verdict keeps the verdict - the next call writes it without a new review', async () => {
  const db = fakeDb(); const store = continuationStore(db.rpc);
  const id = await ident(ctx(twoSenses));
  const row = await store.open(id, { proposal: { translation_ua: ['мати користь від'] }, context: ctx(twoSenses) }, 'call-1');
  assert.equal(await store.reviewed(row.id, 'call-1', { status: 'accepted', effort: 'high' }), true);
  await store.release(row.id, 'call-1', false);   // the publish failed
  const next = await store.find(id);
  assert.equal(next!.status, 'reviewed'); assert.deepEqual(next!.review_evidence, { status: 'accepted', effort: 'high' });
  assert.equal(await store.claim(next!.id, 'call-2'), true);
  assert.equal(await store.close(next!.id, 'call-2', 'closed', 'written'), true);
  assert.equal(await store.find(id), null);
});

test('continuation: only real review timeouts count; two of them fail the row; budget and database errors do not count', async () => {
  const db = fakeDb(); const store = continuationStore(db.rpc);
  const id = await ident(ctx({ no_definition: true }));
  let row = await store.open(id, { proposal: { translation_ua: ['x'] }, context: ctx({ no_definition: true }) }, 'c1');
  assert.deepEqual(await afterDeferral(store, row.id, 'c1', 'budget'), { final: false, timeouts: 0 });
  assert.equal(await store.claim(row.id, 'c2'), true);
  db.failOnce();
  await assert.rejects(afterDeferral(store, row.id, 'c2', 'timeout'));   // the database error: nothing counted
  assert.equal(db.rows[0].timeout_count, 0);
  assert.deepEqual(await afterDeferral(store, row.id, 'c2', 'timeout'), { final: false, timeouts: 1 });
  assert.equal(await store.claim(row.id, 'c3'), true);
  assert.deepEqual(await afterDeferral(store, row.id, 'c3', 'claimed'), { final: false, timeouts: 0 });
  assert.deepEqual(await afterDeferral(store, row.id, 'c3', 'timeout'), { final: true, timeouts: CONTINUATION_TIMEOUT_LIMIT });
  assert.equal(db.rows[0].status, 'failed'); assert.equal(await store.find(id), null);
});

test('batch worker: the final AI_REVIEW_TIMEOUT is not retried; a deferral and other timeouts are', () => {
  assert.equal(isResidueRetryable(200, [{ error: 'AI_REVIEW_TIMEOUT: 2 review timeouts of the same proposal - a technical failure, not a refusal' }]), false);
  assert.equal(isResidueRetryable(200, [{ error: deferredDecision('timeout', '31000 ms') }]), true);
  assert.equal(isResidueRetryable(200, [{ error: deferredDecision('budget') }]), true);
  assert.equal(isResidueRetryable(0, { error: 'timeout' }), true);
});

test('runLimited settles each task on its own', async () => {
  const r = await runLimited([async () => 1, async () => { throw new Error('x'); }, async () => 3], 2);
  assert.deepEqual(r.map(x => x.status), ['fulfilled', 'rejected', 'fulfilled']);
});

// ---- the caller flow (batch path / G7) on the same model of the SQL functions ----
const card = (ctxText: string) => ({ jobId: 'job-1', kind: 'expression', id: 'e-1', lemma: 'ha godt av', selectedContext: ctxText,
  generationRequests: [{ attempt: 0, model: 'gpt-6-luna' }], qualityReview: { status: 'accepted', effort: 'high' } as any });
const settle = (store: any, token: string, c: any, decision: string | null, proposal: any, kept?: any, path: 'generation' | 'g7' = 'generation') =>
  settleContinuations(store, token, [{ ref: 0, candidate: c, path, missing: T, proposal, risky: true, decision, kept }], errorsOf(store));
const errs = new WeakMap<object, any[]>();
const errorsOf = (store: object) => { if (!errs.has(store)) errs.set(store, []); return errs.get(store)!; };

test('flow: a deferred risky item keeps its proposal and history; the next call resumes it without a new generation', async () => {
  const db = fakeDb(); const store = continuationStore(db.rpc); const c = card(ctx(twoSenses));
  const r1 = await settle(store, 'call-1', c, deferredDecision('budget', 'too little time'), { translation_ua: ['мати користь від'] });
  assert.ok(r1.out.has(0)); assert.match(errorsOf(store)[0].error, /AI_REVIEW_DEFERRED: budget/);
  assert.deepEqual(db.rows[0].generation_requests, c.generationRequests); assert.equal(db.rows[0].timeout_count, 0);
  const resumed = await resumeContinuation(store, 'call-2', c, 'generation', T);
  assert.deepEqual(resumed.kept!.row.proposal, { translation_ua: ['мати користь від'] });
  // a third call at the same time does not review it as well
  assert.match(String((await resumeContinuation(store, 'call-3', c, 'generation', T)).skip), /AI_REVIEW_DEFERRED: claimed/);
});

test('flow: two real timeouts end in AI_REVIEW_TIMEOUT (not retried); a database error in between counts nothing', async () => {
  const db = fakeDb(); const store = continuationStore(db.rpc); const c = card(ctx({ no_definition: true }));
  await settle(store, 'c1', c, deferredDecision('timeout', '30000 ms'), { translation_ua: ['x'] });
  const k2 = (await resumeContinuation(store, 'c2', c, 'generation', T)).kept!;
  db.failOnce();   // the release fails: the item still leaves the call, nothing is counted
  const r2 = await settle(store, 'c2', c, deferredDecision('timeout', '30000 ms'), k2.row.proposal, k2);
  assert.ok(r2.out.has(0)); assert.match(errorsOf(store).at(-1).error, /continuation not kept/); assert.equal(db.rows[0].timeout_count, 1);
  db.rows[0].claimed_until = Date.now() - 1;   // the claim of c2 ran out
  const k3 = (await resumeContinuation(store, 'c3', c, 'generation', T)).kept!;
  await settle(store, 'c3', c, deferredDecision('timeout', '30000 ms'), k3.row.proposal, k3);
  const last = errorsOf(store).at(-1).error;
  assert.match(last, /^AI_REVIEW_TIMEOUT: 2 review timeouts/); assert.equal(isResidueRetryable(200, [{ error: last }]), false);
  assert.equal(db.rows[0].status, 'failed');
});

test('flow: an accepted verdict is kept before the publish; a refusal closes the row; a changed G7 proposal supersedes the old row', async () => {
  const db = fakeDb(); const store = continuationStore(db.rpc); const c = card(ctx(twoSenses));
  const acc = await settle(store, 'c1', c, null, { translation_ua: ['a'] });
  assert.ok(acc.accepted.has(0)); assert.equal(db.rows[0].status, 'reviewed'); assert.deepEqual(db.rows[0].review_evidence, c.qualityReview);
  const db2 = fakeDb(); const store2 = continuationStore(db2.rpc);
  await settle(store2, 'c1', c, deferredDecision('budget'), { translation_ua: ['b'] });
  const k = (await resumeContinuation(store2, 'c2', c, 'generation', T)).kept!;
  await settle(store2, 'c2', c, 'AI_POS_SENSE_REVIEW_REJECTED', k.row.proposal, k);
  assert.equal(db2.rows[0].status, 'closed');
  assert.equal(db2.rows[0].refusal_code, 'AI_POS_SENSE_REVIEW_REJECTED');   // C-1207-11: the generation refusal is kept too
  const db3 = fakeDb(); const store3 = continuationStore(db3.rpc);
  await settle(store3, 'c1', c, deferredDecision('budget'), { translation_ua: ['old pair'] }, undefined, 'g7');
  const r = await resumeContinuation(store3, 'c2', c, 'g7', T, { translation_ua: ['changed pair'] });
  assert.equal(r.kept, undefined); assert.equal(db3.rows[0].status, 'superseded');
});
