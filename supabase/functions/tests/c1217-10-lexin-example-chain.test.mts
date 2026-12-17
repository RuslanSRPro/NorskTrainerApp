// C-1217-10 / 11 (D118, 17.12.2026): the whole way of a Lexin example - refused, failed technically, fallback, what is recorded.
// node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { exampleNeed } from '../ai-enrichment-worker/card-example-need.ts';
import { CONTENT_RULES_VERSION } from '../ai-enrichment-worker/translation-review-policy.ts';
import { isResidueRetryable } from '../_shared/d10-enrichment-residue-policy.ts';
import { ENRICHMENT_REVIEW_PATTERN } from '../_shared/d10-review-decisions.ts';

const env: Record<string, string> = { SUPABASE_URL: 'https://test.invalid', SUPABASE_SERVICE_ROLE_KEY: 'k', OPENAI_API_KEY: 'k', GEMINI_API_KEY: 'k' };
let served: any; let net: any;
(globalThis as any).fetch = (u: any, init: any) => net(u, init);   // one address: a module may keep the fetch it found
(globalThis as any).Deno.env.get = (k: string) => env[k];
(globalThis as any).Deno.serve = (h: any) => { served = h; };
const A = '00000000-0000-4000-8000-000000000001', B = '00000000-0000-4000-8000-000000000002', JOB = '00000000-0000-4000-8000-000000000009';
const article = { article_id: 7, lemmas: [{ lemma: 'brå', paradigm_info: [{ to: null, tags: ['ADJ'] }] }], body: { definitions: [{ id: 1, type_: 'definition',
  elements: [{ id: 2, type_: 'definition', elements: [{ type_: 'explanation', content: 'plutselig', items: [] }] }] }] } };
const card = (id: string) => ({ id, lemma: 'brå', pos: 'adjective', verification_evidence: { Ordbokene: { status: 'done', evidence: { raw_preview: { article_ids: ['7'], dictionary_code: 'bm', pos: 'adjective' } } } } });
const sentence = (id: string, lexeme_id: string, text: string) => ({ id, lexeme_id, expression_id: null, language_code: 'nb', source: 'lexin', source_entry_id: 5, translation_uk: null as string | null, example_text: text, enrichment_evidence: {} as any });
// tables in memory: filters filter, updates change the rows and return them
let db: Record<string, any[]> = {}; let calls: string[] = [];
const table = (name: string) => { const f: ((r: any) => boolean)[] = []; let patch: any = null;
  const q: any = { select: () => q, order: () => q, limit: () => q, range: () => q, update: (p: any) => { patch = p; return q; },
    eq: (k: string, v: any) => { f.push((r) => r[k] === undefined || r[k] === v); return q; }, in: (k: string, v: any[]) => { f.push((r) => v.includes(r[k])); return q; },
    is: (k: string, v: any) => { f.push((r) => (r[k] ?? null) === v); return q; },
    then: (ok: any) => { const rows = (db[name] ?? []).filter((r) => f.every((x) => x(r))); if (patch) for (const r of rows) Object.assign(r, patch); return Promise.resolve(ok({ data: rows.map((r) => ({ ...r })), error: null })); } };
  return q; };
let translatorPrompt = '';
let shownRows: any[] = [], cardUk = 'раптовий';   // what the card shows (C-1218-03)
let outcomes: any[] = []; let sent: any[] = []; let pageItems: any[] = [];
const worker = { from: (name: string) => name === 'lexeme_processing_items' ? items() : table(name), rpc: async (name: string, a?: any) => /enrichment/.test(name) ? batchRpc(name, a) : ({ data: name === 'd10_card_translation_basis_v1' ? [A, B].map((lexeme_id) => ({ lexeme_id, language_code: 'uk', value: cardUk, source: 'lexin', entry_id: '5' })) : name === 'get_canonical_lexeme_examples_v1' ? shownRows : [], error: null }) };
const items = () => { const q: any = new Proxy({}, { get: (_o, k) => k === 'then' ? (ok: any) => ok({ data: pageItems, error: null, count: pageItems.length }) : () => q }); return q; };
const batchRpc = (name: string, a: any) => { if (name === 'd10_record_enrichment_outcome_v1') outcomes.push([a.p_item_id, a.p_status, a.p_outcome_code]);
  return { data: name === 'd10_enrichment_residue_attempts_v1' ? [] : name === 'd10_claim_enrichment_budget_v1' ? a.p_item_ids.map((x: string) => ({ item_id: x, started_at: 't' })) : name === 'd10_enrichment_residue_summary_v1' ? { ok: true, waiting: 0, failed: 0 } : null, error: null }; };
(globalThis as any).__fakeSupabase = worker;
type Model = { translate?: (refs: any[]) => any[] | Response; review?: (refs: any[]) => any[] | Response };
const list = (text: string) => JSON.parse(text.slice(text.lastIndexOf('\n[{') + 1));
async function lexin(model: Model, ids = [A]) {
  calls = [];
  net = async (u: any, init: any) => {
    if (String(u).includes('ord.uib.no')) return new Response(JSON.stringify(article));
    const body = JSON.parse(init.body); assert.ok(String(u).includes('openai'), 'C-1218-08: no Gemini in this worker');
    const openai = body.text.format.name !== 'word_review';   // translate, not review
    const text = body.input, at = text.indexOf('[{"ref"'), refs = openai ? list(text) : JSON.parse(text.slice(at, text.lastIndexOf(']') + 1));
    if (openai) translatorPrompt = text;
    calls.push(openai ? 'translate' : 'review');
    const out = openai ? (model.translate ?? ((r) => r.map((x: any) => ({ ref: x.ref, example_translation_ua: 'раптовий рух', example_highlights_nb: ['brå'], example_highlights_uk: ['раптовий'] }))))(refs) : (model.review ?? yes)(refs);
    if (out instanceof Response) return out;
    return new Response(JSON.stringify({ status: 'completed', output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: out }) }] }] }));
  };
  return (await (await served(new Request('https://x', { method: 'POST', headers: { authorization: 'Bearer k' }, body: JSON.stringify({ lexeme_ids: ids, job_id: JOB }) }))).json());
}
const verdict = (x: any, ok: boolean, reason = '') => ({ ref: x.ref, lemma: x.lemma, pos: x.pos, supported: ok, translation_supported: true, example_supported: ok, target_realized: true, form_supported: true,
  highlights_supported: true, highlights_nb: true, highlights_uk: true, language_pair_supported: true, uk_scope_supported: true, en_scope_supported: true, uk_well_formed: true, same_selected_sense: true, quality_reason: '', reason, translation_pairs: [] });
const yes = (refs: any[]) => refs.map((x) => verdict(x, true)), no = (refs: any[]) => refs.map((x) => verdict(x, false, 'AI_POS_SENSE_REVIEW_REJECTED-like: another sense'));
await import('../lexin-example-translation-worker/index.ts');
const fresh = () => { db = { lexemes: [card(A), card(B)], entity_examples: [sentence('a1', A, 'en brå bevegelse'), sentence('a2', A, 'en brå slutt'), sentence('a3', A, 'et brått fall'), sentence('b1', B, 'en brå sving')] }; };
const rejected = () => db.entity_examples.filter((e) => e.enrichment_evidence.ai_translation_rejected).map((e) => e.id);

test('accepted: one translated example, nothing is open', async () => {
  fresh(); const r = await lexin({});
  assert.deepEqual([r.ok, r.errors, r.written_lexeme_ids, r.kept_lexeme_ids], [true, [], [A], []], JSON.stringify(r));
});
test('both sentences refused: the card is named as refused, retried, and not paid again in this job', async () => {
  fresh(); const r = await lexin({ review: no });
  assert.deepEqual([r.ok, r.errors.length, r.written_lexeme_ids, rejected()], [true, 1, [], ['a1', 'a2']], JSON.stringify(r));
  const text = JSON.stringify(r.errors[0]);
  assert.ok(text.includes(A) && /LEXIN_EXAMPLE_REFUSED:/.test(text) && isResidueRetryable(200, [text]), text);
  assert.ok(!ENRICHMENT_REVIEW_PATTERN.test(text), 'the words of the reviewer are no code of the batch worker');
  const again = await lexin({}); assert.deepEqual([calls, /REFUSED/.test(again.errors[0].error)], [[], true]);
});
test('no verdict (503 of the translator or the reviewer, an empty answer) is recorded nowhere as a refusal and is retried', async () => {
  for (const m of [{ translate: () => new Response('busy', { status: 503 }) }, { review: () => new Response('busy', { status: 503 }) }, { translate: () => [] }, { review: () => [] }] as Model[]) {
    fresh(); const r = await lexin(m);
    assert.match(String(r.errors[0]?.error), /^LEXIN_EXAMPLE_TECHNICAL:/, JSON.stringify(r)); assert.deepEqual(rejected(), []);
    assert.equal(isResidueRetryable(200, [JSON.stringify(r.errors[0])]), true);
    assert.deepEqual((await lexin({})).written_lexeme_ids, [A], 'the next attempt translates it');
  }
});
test('C-1218-08: the review of one sentence fails beside others -> its card is open, not refused; the neighbour is written', async () => {
  fresh(); const r = await lexin({ review: (refs) => JSON.stringify(refs).includes('sving') ? yes(refs) : new Response('busy', { status: 503 }) }, [A, B]);
  assert.deepEqual([r.written_lexeme_ids, r.errors.map((e: any) => e.lexeme_id), rejected()], [[B], [A], []], JSON.stringify(r)); assert.match(String(r.errors[0].error), /^LEXIN_EXAMPLE_TECHNICAL:/);
});
test('C-1218-10: the card got another translation -> the Lexin sentence translated for the old one is checked again, not forgotten', async () => {
  const old = () => { fresh(); db.entity_examples = [{ ...sentence('a1', A, 'en brå bevegelse'), translation_uk: 'різкий рух', enrichment_evidence: { ai_translation: { translation_value: 'різкий рух' },
    card_sense_check: { status: 'accepted', rules: CONTENT_RULES_VERSION, card_translation: 'інший', card_sense_ref: null, example_nb: 'en brå bevegelse', translation_uk: 'різкий рух' } } }]; };
  old(); let r = await lexin({}); assert.deepEqual([calls, r.kept_lexeme_ids, db.entity_examples[0].translation_uk], [['review'], [A], 'різкий рух'], JSON.stringify(r));
  assert.deepEqual([db.entity_examples[0].enrichment_evidence.card_sense_check.status, db.entity_examples[0].enrichment_evidence.card_sense_check.card_translation], ['accepted', cardUk]);
  r = await lexin({}); assert.deepEqual([calls, r.errors], [[], []], 'accepted for today: not paid again');
  old(); let n = 0; r = await lexin({ review: (refs) => n++ ? yes(refs) : no(refs) }); assert.deepEqual([calls, r.written_lexeme_ids, db.entity_examples[0].translation_uk], [['review', 'translate', 'review'], [A], 'раптовий рух'], JSON.stringify(r));
});
test('a refused card does not hide behind a finished neighbour', async () => {
  fresh(); const r = await lexin({ review: (refs) => refs.map((x) => verdict(x, x.ref === Math.max(...refs.map((y) => y.ref)) && JSON.stringify(x).includes('sving'), 'another sense')) }, [A, B]);
  assert.deepEqual([r.written_lexeme_ids, r.errors.map((e: any) => e.lexeme_id)], [[B], [A]], JSON.stringify(r));
});
test('the AI example: while Lexin was not tried the word step waits for it; after the refusal it does not', () => {
  const row = (ev: any) => ({ id: 'x', source: 'lexin', example_text: 'en brå slutt', translation_uk: null, enrichment_evidence: ev });
  const need = (ev: any, jobId: string | null = JOB) => exampleNeed([row(ev)], [{ id: 'x', sense_class: 'own', translated: false }], { revalidateAi: true, stale: () => false, translated: (r) => !!r.translation_uk, norwegian: () => true, cardIsWord: true, jobId });
  assert.equal(need({}).waitForLexinTranslation, true);
  assert.equal(need({ ai_translation_rejected: { job_id: JOB } }).waitForLexinTranslation, true, 'one refusal is no decision about the card');
  assert.equal(need({ ai_translation_rejected: { job_id: JOB, card_refused: true } }).waitForLexinTranslation, false);
  assert.equal(need({ ai_translation_rejected: { job_id: 'old', card_refused: true } }).waitForLexinTranslation, true, 'an old refusal, a new audit: Lexin first');
});

// ---- the batch worker
const W = await import('../job-enrichment-batch-worker/index.ts');
async function page(answers: Record<string, any>, summary: any = {}) {
  outcomes = []; sent = []; pageItems = [{ id: 'iA', lexeme_id: A, match_type: 'token', result_summary: summary }, { id: 'iB', lexeme_id: B, match_type: 'token', result_summary: {} }];
  net = async (u: any, init: any) => { const f = String(u).split('/').pop()!; sent.push([f, JSON.parse(init.body).lexeme_ids]); return new Response(JSON.stringify(answers[f])); };
  await (W as any).enqueueLexinExampleTranslation(JOB, 0, 8);
  return Object.fromEntries(outcomes.map(([i, s, c]) => [i, `${s}/${c}`]));
}
const refusedAnswer = { ok: true, written_lexeme_ids: [], kept_lexeme_ids: [B], errors: [{ lexeme_id: A, error: 'LEXIN_EXAMPLE_REFUSED: another sense' }] };
test('batch: a refusal is an open item, a kept translation is «kept», not «not needed»', async () => {
  fresh(); assert.deepEqual(await page({ 'lexin-example-translation-worker': refusedAnswer }), { iA: 'retry/retryable_batch_error', iB: 'done/ai_kept' });
});
test('batch: after the refusal the card goes to the word step for an AI example, the neighbour stays with Lexin', async () => {
  fresh(); db.entity_examples[0].enrichment_evidence = { ai_translation_rejected: { job_id: JOB, card_refused: true } };
  const lexinAnswer = { ok: true, written_lexeme_ids: [B], kept_lexeme_ids: [], errors: [] };
  const r = await page({ 'lexin-example-translation-worker': lexinAnswer, 'ai-enrichment-worker': { ok: true, errors: [], processed: [{ id: A, translations_written: 0, example_written: true }] } });
  assert.deepEqual(sent.sort(), [['ai-enrichment-worker', [A]], ['lexin-example-translation-worker', [B]]]); assert.deepEqual(r, { iA: 'done/ai_example_written', iB: 'done/ai_written' });
  const refusedToo = await page({ 'lexin-example-translation-worker': lexinAnswer, 'ai-enrichment-worker': { ok: true, processed: [], errors: [{ id: A, error: 'AI_EXAMPLE_REVIEW_REJECTED: x' }] } });
  assert.equal(refusedToo.iA, 'no_data/ai_review_rejected', 'a visible problem, not «not needed»');
  db.entity_examples[0].enrichment_evidence.ai_translation_rejected.job_id = 'an earlier job';
  await page({ 'lexin-example-translation-worker': lexinAnswer }); assert.deepEqual(sent, [['lexin-example-translation-worker', [A, B]]], 'a new job tries Lexin first again');
});
test('batch: a card without a confirmed part of speech has no AI example: the refusal is its visible final outcome', async () => {
  fresh(); db.entity_examples[0].enrichment_evidence = { ai_translation_rejected: { job_id: JOB, card_refused: true } };
  const r = await page({ 'lexin-example-translation-worker': refusedAnswer }, { card_pos_not_confirmed: true });
  assert.deepEqual([sent.map((x) => x[0]), r.iA], [['lexin-example-translation-worker'], 'no_data/ai_review_rejected']);
});

// C-1217-12 (the user's table, 17.12): the two sentences of ONE card in every combination, through both workers
const who = (x: any) => JSON.stringify(x).includes('bevegelse') ? 1 : 2;   // the first / the second sentence
const uk = (refs: any[]) => refs.map((x: any) => ({ ref: x.ref, example_translation_ua: 'раптовий рух', example_highlights_nb: ['brå'], example_highlights_uk: ['раптовий'] }));
async function nextCalls() { const ai = { ok: true, errors: [], processed: [{ id: A, translations_written: 0, example_written: true }] };
  await page({ 'lexin-example-translation-worker': { ok: true, written_lexeme_ids: [A, B], kept_lexeme_ids: [], errors: [] }, 'ai-enrichment-worker': ai });
  return sent.filter((x) => x[1].includes(A)).map((x) => x[0]); }
const AI = ['ai-enrichment-worker'], LEXIN = ['lexin-example-translation-worker'];
const firstRefused = (second: 'refused' | 'accepted' | 'technical') => ({ translate: (refs: any[]) => uk(refs.filter((x) => second !== 'technical' || who(x) === 1)),
  review: (refs: any[]) => refs.map((x) => verdict(x, who(x) === 2 && second === 'accepted', 'another sense')) }) as Model;
test('refused + refused -> the AI example', async () => {
  fresh(); const r = await lexin(firstRefused('refused'));
  assert.match(r.errors[0].error, /^LEXIN_EXAMPLE_REFUSED/); assert.deepEqual(await nextCalls(), AI);
});
test('refused + technical failure -> the second sentence is checked again, alone; only its verdict decides', async () => {
  for (const [then, next] of [['accepted', null], ['refused', AI], ['technical', LEXIN]] as const) {
    fresh(); const r = await lexin(firstRefused('technical'));
    assert.match(r.errors[0].error, /^LEXIN_EXAMPLE_TECHNICAL/); assert.deepEqual([rejected(), await nextCalls()], [['a1'], LEXIN], 'no AI example after one refusal');
    let asked: number[] = []; const m = firstRefused(then); const b = await lexin({ ...m, translate: (refs) => { asked.push(...refs.map(who)); return m.translate!(refs); } });
    assert.ok(asked.length > 0 && asked.every((x) => x === 2), 'the refused first sentence is not paid again');
    if (next) assert.deepEqual(await nextCalls(), next, then); else assert.deepEqual([b.written_lexeme_ids, b.errors], [[A], []]);
  }
});
test('refused + not checked yet (the call was cut between two writes) -> the second sentence is checked', async () => {
  fresh(); db.entity_examples[0].enrichment_evidence = { ai_translation_rejected: { job_id: JOB } };
  assert.deepEqual(await nextCalls(), LEXIN); assert.deepEqual((await lexin(firstRefused('accepted'))).written_lexeme_ids, [A]);
});
test('refused + accepted -> Lexin is used, the card is finished', async () => {
  fresh(); const r = await lexin(firstRefused('accepted'));
  assert.deepEqual([r.written_lexeme_ids, r.errors, db.entity_examples[1].translation_uk], [[A], [], 'раптовий рух']); assert.deepEqual(await nextCalls(), LEXIN);
});
test('an old refusal and a new audit -> both sentences are checked again', async () => {
  fresh(); for (const i of [0, 1]) db.entity_examples[i].enrichment_evidence = { ai_translation_rejected: { job_id: 'old', card_refused: true } };
  assert.deepEqual(await nextCalls(), LEXIN); let n = 0; await lexin({ translate: (refs) => { n = Math.max(n, refs.length); return uk(refs); } }); assert.equal(n, 2);
});
test('the decision about the card could not be written -> no AI example, another attempt', async () => {
  fresh(); const from = worker.from; worker.from = (name: string) => { const q = from(name); const up = q.update; q.update = (p: any) => p.enrichment_evidence?.ai_translation_rejected?.card_refused
    ? { eq: () => ({ is: () => ({ select: async () => ({ data: null, error: { message: 'connection reset' } }) }) }) } : up(p); return q; };
  try { assert.match((await lexin(firstRefused('refused'))).errors[0].error, /^LEXIN_EXAMPLE_TECHNICAL/); } finally { worker.from = from; }
  assert.deepEqual(await nextCalls(), LEXIN); assert.match((await lexin({})).errors[0].error, /^LEXIN_EXAMPLE_REFUSED/); assert.deepEqual([calls, await nextCalls()], [[], AI], 'written now, nothing paid again');
});
// C-1217-13 (the user's second remark, 17.12): the refusal of a sentence that was not really written is no refusal of the card
const breakWrite = (hit: (p: any, id: string) => boolean, result: any) => { const from = worker.from; worker.from = (name: string) => { const q = from(name), up = q.update, eq = q.eq; let patch: any = null;
  q.update = (p: any) => { patch = p; return up(p); };
  q.eq = (k: string, v: any) => { if (patch && k === 'id' && hit(patch, v)) { const dead: any = new Proxy({}, { get: (_o, m) => m === 'then' ? (ok: any) => ok(result) : () => dead }); return dead; } return eq(k, v); };
  return q; }; return () => { worker.from = from; }; };
for (const [name, result] of [['an SQL error', { data: null, error: { message: 'connection reset' } }], ['no error, zero rows changed', { data: [], error: null }]] as const) {
  test(`both refused, the second refusal is not written (${name}) -> no common mark, no AI example`, async () => {
    fresh(); const undo = breakWrite((p, id) => id === 'a2' && !!p.enrichment_evidence?.ai_translation_rejected, result);
    try { assert.match((await lexin(firstRefused('refused'))).errors[0].error, /^LEXIN_EXAMPLE_TECHNICAL/); } finally { undo(); }
    assert.deepEqual([db.entity_examples.some((e) => e.enrichment_evidence.ai_translation_rejected?.card_refused), await nextCalls()], [false, LEXIN]);
    const r = await lexin(firstRefused('refused')); assert.match(r.errors[0].error, /^LEXIN_EXAMPLE_REFUSED/); assert.deepEqual(await nextCalls(), AI, 'complete now');
  });
  test(`the common mark itself is not written (${name}) -> no AI example`, async () => {
    fresh(); const undo = breakWrite((p) => p.enrichment_evidence?.ai_translation_rejected?.card_refused === true, result);
    try { assert.match((await lexin(firstRefused('refused'))).errors[0].error, /^LEXIN_EXAMPLE_TECHNICAL/); } finally { undo(); }
    assert.deepEqual(await nextCalls(), LEXIN);
  });
}

// ---- C-1218-03 (D123): what the card shows is checked too; another Lexin sentence, then the AI example
const { pairAccepted, lexinSentenceOrder } = await import('../_shared/lexin-example-order.ts');
const { CONTENT_RULES_VERSION: RULES, EXAMPLE_SENTENCE_RULE } = await import('../ai-enrichment-worker/translation-review-policy.ts');
const place = (e: any, sub: number) => { e.enrichment_evidence.source = { example: { index: null, sub_id: sub } }; return e; };
const withPair = (ids = ['a1']) => { fresh(); db.entity_examples.forEach((e, i) => place(e, 10 + i)); for (const e of db.entity_examples) if (ids.includes(e.id)) e.translation_uk = `переклад Lexin ${e.id}`;
  shownRows = [{ lexeme_id: A, ...db.entity_examples.find((e) => e.id === ids[0]) }]; };
const row = (id: string) => db.entity_examples.find((e) => e.id === id)!;
const judge = (bad: string[]) => (refs: any[]) => refs.map((x) => verdict(x, !bad.some((b) => JSON.stringify(x.answer).includes(b)), 'another sense'));
test('D123: a right Lexin pair is checked once, kept word for word, and not paid again for the same card', async () => {
  withPair(); let r = await lexin({}); assert.deepEqual([calls, r.errors, r.kept_lexeme_ids, row('a1').translation_uk], [['review'], [], [A], 'переклад Lexin a1']);
  const c = row('a1').enrichment_evidence.card_sense_check; assert.deepEqual([c.status, c.card_translation, c.rules, row('a1').enrichment_evidence.ai_translation], ['accepted', 'раптовий', RULES, undefined]);
  shownRows = [{ lexeme_id: A, ...row('a1') }]; await lexin({}); assert.deepEqual(calls, [], 'same translation, sense, pair, rules');
  cardUk = 'різкий'; try { await lexin({}); assert.deepEqual(calls, ['review'], 'the card shows another translation'); } finally { cardUk = 'раптовий'; }
  row('a1').enrichment_evidence.card_sense_check.rules = 'old'; shownRows = [{ lexeme_id: A, ...row('a1') }]; await lexin({}); assert.deepEqual(calls, ['review'], 'other rules');
});
test('D123: the pair does not fit -> the next pair of Lexin; the refused row keeps its text and is marked, nothing is translated', async () => {
  withPair(['a1', 'a3']); const r = await lexin({ review: judge(['Lexin a1']) });
  assert.deepEqual([r.errors, row('a1').translation_uk, row('a1').enrichment_evidence.card_sense_check.status, row('a3').enrichment_evidence.card_sense_check.status], [[], 'переклад Lexin a1', 'refused', 'accepted'], JSON.stringify(r));
  assert.equal(row('a2').translation_uk, null, 'a pair of Lexin comes before a sentence the AI must translate');
});
test('D123: no pair fits -> a Lexin sentence translated by AI; that refused too -> the card goes to the AI example', async () => {
  withPair(); let r = await lexin({ review: judge(['Lexin a1']) }); assert.deepEqual([r.errors, r.written_lexeme_ids, row('a2').translation_uk], [[], [A], 'раптовий рух']);
  assert.ok(translatorPrompt.includes(EXAMPLE_SENTENCE_RULE), 'the translator of a Lexin sentence has the rule its reviewer judges by');
  withPair(); r = await lexin({ review: no }); assert.match(r.errors[0].error, /^LEXIN_EXAMPLE_REFUSED/); assert.deepEqual([await nextCalls(), row('a1').translation_uk], [AI, 'переклад Lexin a1']);
  await lexin({}); assert.deepEqual(calls, [], 'not paid twice in one job');
  const rows = db.entity_examples.filter((e) => e.lexeme_id === A);
  const need = exampleNeed(rows as any, rows.map((e) => ({ id: e.id, sense_class: e.id === 'a1' ? 'refused' : 'own', translated: !!e.translation_uk })), { revalidateAi: true, stale: () => false, translated: (x) => !!x.translation_uk, norwegian: () => true, cardIsWord: true, jobId: JOB });
  assert.deepEqual([need.usable, need.waitForLexinTranslation], [false, false], 'the third sentence does not hold the card for ever');
});
test('D123: no verdict about the shown pair -> nothing is replaced, marked or translated; the card is tried again', async () => {
  for (const m of [{ review: () => new Response('busy', { status: 503 }) }, { review: () => [] }] as Model[]) {
    withPair(); const r = await lexin(m); assert.match(r.errors[0].error, /^LEXIN_EXAMPLE_TECHNICAL/);
    assert.deepEqual([row('a1').enrichment_evidence.card_sense_check, row('a2').translation_uk, calls.includes('translate')], [undefined, null, false]); }
});
test('D123: a carried AI translation accepted under earlier rules is judged again; refused -> made anew, else the next sentence, and it is not shown', async () => {
  const carried = async (rules: string | undefined, m: Model) => { fresh(); shownRows = []; await lexin({}); const e = row('a1'); e.enrichment_evidence.ai_translation = { ...e.enrichment_evidence.ai_translation, carried_over_at: 't', job_id: 'old' };
    e.enrichment_evidence.ai_translation.review.rules = rules; shownRows = [{ lexeme_id: A, ...structuredClone(e) }]; return lexin(m); };
  await carried(RULES, {}); assert.deepEqual(calls, [], 'the same context and rules: the result is kept');
  await carried(undefined, {}); assert.deepEqual(calls, ['review']);
  const r = await carried(undefined, { review: (refs) => refs.map((x) => verdict(x, JSON.stringify(x).includes('slutt'), 'another sense')) });
  assert.deepEqual([r.errors, row('a1').enrichment_evidence.card_sense_check.status, row('a2').translation_uk], [[], 'refused', 'раптовий рух'], JSON.stringify(r));
});
// C-1218-11 (the user's independent check of C-1218-10): the shown pair a1 + the reserve a2 with an AI translation made for an earlier card
const withReserve = () => { withPair(); Object.assign(row('a2'), { translation_uk: 'старий переклад', enrichment_evidence: { ...row('a2').enrichment_evidence, ai_translation: { translation_value: 'старий переклад' } } }); };
test('C-1218-11: the shown pair fits -> the reserve translation is not even asked about', async () => {
  withReserve(); const r = await lexin({}); assert.deepEqual([calls, r.errors, row('a2').translation_uk], [['review'], [], 'старий переклад'], JSON.stringify(r));
});
test('C-1218-11: the shown pair is refused, the reserve translation fits -> it is kept, nothing is translated again', async () => {
  withReserve(); const r = await lexin({ review: judge(['Lexin a1']) });
  assert.deepEqual([calls, r.errors, row('a1').enrichment_evidence.card_sense_check.status, row('a2').enrichment_evidence.card_sense_check.status, row('a2').translation_uk, row('a3').translation_uk],
    [['review', 'review'], [], 'refused', 'accepted', 'старий переклад', null], JSON.stringify(r));
});
test('C-1218-11: no verdict about the reserve translation -> it is no refusal: not replaced, not marked', async () => {
  withReserve(); const r = await lexin({ review: (refs) => JSON.stringify(refs).includes('Lexin a1') ? no(refs) : new Response('busy', { status: 503 }) });
  assert.deepEqual([row('a2').translation_uk, row('a2').enrichment_evidence.ai_translation_rejected, row('a2').enrichment_evidence.card_sense_check], ['старий переклад', undefined, undefined]);
  assert.match(r.errors[0].error, /^LEXIN_EXAMPLE_TECHNICAL/);
  const again = await lexin({}); assert.deepEqual([calls, again.errors, row('a2').translation_uk], [['review'], [], 'старий переклад'], 'the next attempt asks about it alone');
});
test('C-1218-11: the reserve translation is wrong -> made anew; the Norwegian sentence has another meaning -> not translated again', async () => {
  withReserve(); let r = await lexin({ review: (refs) => refs.map((x) => verdict(x, !/Lexin a1|старий/.test(JSON.stringify(x)), 'wrong Ukrainian')) });
  assert.deepEqual([r.errors, row('a2').translation_uk], [[], 'раптовий рух'], JSON.stringify(r));
  withReserve(); r = await lexin({ review: (refs) => refs.map((x) => JSON.stringify(x).includes('старий') ? { ...verdict(x, false, 'another meaning'), example_check: { same_as_card: false } } : verdict(x, !JSON.stringify(x).includes('Lexin a1'), 'x')) });
  assert.deepEqual([translatorPrompt.includes('en brå slutt'), row('a2').translation_uk, row('a2').enrichment_evidence.card_sense_check.status, row('a3').translation_uk, r.errors], [false, 'старий переклад', 'refused', 'раптовий рух', []], JSON.stringify([calls, r]));
});
test('D123: the order of Lexin, not the random row id', () => {
  const e = (id: string, sub: number | null, index: number | null = null, entry = 1) => ({ id, source_entry_id: entry, enrichment_evidence: { source: { example: { sub_id: sub, index } } } });
  assert.deepEqual([e('a', 178), e('b', 88), e('c', 118), e('d', 1, null, 2), e('0', null)].sort(lexinSentenceOrder).map((x) => x.id), ['b', 'c', 'a', '0', 'd']);
  assert.deepEqual([e('a', 5, 1), e('b', 9, 0)].sort(lexinSentenceOrder).map((x) => x.id), ['b', 'a'], 'the pair number first');
  assert.equal(pairAccepted({}, null, RULES), false);
  shownRows = [];
});
