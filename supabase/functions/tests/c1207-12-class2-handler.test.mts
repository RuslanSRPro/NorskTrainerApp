// C-1207-12 (decided 08.12.2026): class 2 of C-1207-11 proven at handler level, reproducibly (no live model):
//  1. the G7 refusal (the reviewer's reason) is in the generation request that is actually sent;
//  2. the same refused translation with another example is blocked WITHOUT a reviewer call; a refusal of the example
//     alone creates no such block (the database lists only refusals that name the translation: SQL test of
//     d10_ai_review_refused_translations_v1 and c1207-12-class2-pg.test.mts).
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-12-class2-handler.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisReadFromTables } from './helpers/basis-read-from-tables.mts';   // C-1207-19 stage B

const env: Record<string, string> = { GEMINI_API_KEY: 'test-key', OPENAI_API_KEY: 'test-key' };
(globalThis as any).Deno.env.get = (k: string) => env[k];
// one dispatcher installed BEFORE the import: _shared/source-request.ts binds globalThis.fetch when it loads (Gemini goes
// through sourceFetch), so a later replacement would not see the generation request
let current: ((u: any, init: any) => Promise<Response>) | null = null;
(globalThis as any).fetch = (u: any, init: any) => current ? current(u, init) : Promise.reject(new Error('network call is forbidden in this test'));
const W = await import('../ai-enrichment-worker/index.ts');

const REASON = 'uk «сильне відмінювання» names noun declension; for verbs the Ukrainian term is «сильне дієвідмінювання»';
const source = { provider: 'Ordbokene', dictionary: 'bm', article_id: '105467' };
const context = JSON.stringify({ basis: 'expression', expression_id: 'e-sb', lemma: 'sterk bøyning', pos: 'expression',
  definitions: ['bøyning av verb med vokalskifte i stammen'], examples: [], sources: [source],
  translation_constraints: ['Translate the whole expression in its attested sense, not its individual words.'] });
const oldEvidence = { review: { approved_proposal: { context: JSON.parse(context), answer: {} } } };
const oldRow = (lang: string, translation: string) => ({ id: `r-${lang}`, language_code: lang, translation, source: 'ai_fallback',
  translation_type: 'expression_primary', translation_rank: 1, enrichment_evidence: oldEvidence });

function fakeSupabase() {
  const q: any = (table: string) => {
    const b: any = { select: () => b, eq: () => b, in: () => b, limit: () => b, order: () => b,
      then: (res: any) => res({ data: table === 'entity_translations'
        ? [oldRow('uk', 'сильне відмінювання'), oldRow('en', 'strong inflection')] : [], error: null }) };
    for (const m of ['insert', 'update', 'upsert', 'delete']) b[m] = () => b;
    return b;
  };
  return { from: q, rpc: (name: string, args: any) => name === 'd10_basis_read_v1' ? basisReadFromTables(q, args) : Promise.resolve({ data: null, error: null }) } as any;
}
// the reviewer's refusal of the translation (OpenAI Responses format, the expression review schema)
const refusalVerdict = (lemma: string) => ({ status: 'completed', usage: {}, output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: [{
  ref: 0, lemma, meaning_uk: false, meaning_en: true, natural_uk: false, example_sense: true, example_translation: true,
  target_realized: true, form_supported: true, highlights: true, highlights_nb: true, highlights_uk: true, reason: REASON,
  translation_reason: REASON, example_reason: '', uk_scope_supported: false, en_scope_supported: true, uk_well_formed: true,
  same_selected_sense: true, quality_reason: REASON,
  translation_pairs: [{ index: 0, sense_ref: '', uk_supported: false, uk_well_formed: true, en_supported: true, same_sense: true, reason: REASON }],
}] }) }] }] });

function withFetch(handler: (url: string, body: string) => Response | Promise<Response>) {
  const calls: Array<{ url: string; body: string }> = [];
  current = async (u: any, init: any) => { const url = String(u instanceof Request ? u.url : u), body = String(init?.body ?? '');
    calls.push({ url, body }); return handler(url, body); };
  return { calls, restore: () => { current = null; } };
}
const json = (x: unknown) => new Response(JSON.stringify(x), { status: 200, headers: { 'Content-Type': 'application/json' } });

test('1: the G7 refusal reaches the generation request that is sent (reviewer refusal -> g7Old -> request body)', async () => {
  const c: any = { kind: 'expression', id: 'e-sb', lemma: 'sterk bøyning', pos: 'expression', revalidateAi: true,
    diagnoseOnly: false, selectedContext: context };
  const pending = [{ candidate: c, missing: ['translation_ua', 'translation_en'], needsReview: [], existingEnglishTranslation: null }];
  const errors: any[] = [];
  const f = withFetch((url) => url.includes('openai.com') ? json(refusalVerdict('sterk bøyning')) : new Response('no', { status: 500 }));
  try {
    await leased(W.reviewExistingTranslations)(fakeSupabase(), pending as any, [], errors,
      { store: {} as any, claimToken: 't', deadlineAt: Date.now() + 120000, dryRun: true });
  } finally { f.restore(); }
  assert.ok(f.calls.some((x) => x.url.includes('openai.com')), 'the old translation was reviewed');
  assert.ok(c.g7Old, `G7 refused the old translation (errors: ${JSON.stringify(errors).slice(0, 300)})`);
  assert.match(String(c.g7Old.reason), /дієвідмінювання/);
  // the generation of this card (attempt 0) - the request built by runChunk and sent by callGeminiBatch
  const inputs = W.generationInputs(pending as any, 0);
  assert.match(String(inputs[0].previous_rejection), /сильне відмінювання/);
  const g = withFetch(() => new Response('stop after capture', { status: 500 }));
  try { await W.callGeminiBatch(inputs).catch(() => null); } finally { g.restore(); }
  const sent = g.calls.find((x) => x.url.includes('generativelanguage'));
  assert.ok(sent, 'a generation request was sent');
  const body = JSON.parse(sent!.body);
  const prompt = JSON.stringify(body);
  assert.ok(prompt.includes('previous_rejection'), 'the request carries previous_rejection');
  assert.ok(prompt.includes('дієвідмінювання') && prompt.includes('сильне відмінювання'), 'the reviewer\'s reason and the refused translation are in the sent request');
  // control: without a G7 refusal the first generation carries no previous_rejection
  assert.equal(W.generationInputs([{ ...pending[0], candidate: { ...c, g7Old: undefined } }] as any, 0)[0].previous_rejection, undefined);
});

// a store whose database answer is the one of d10_ai_review_refused_translations_v1 for this job / card / basis / rules
function storeAnswering(rows: unknown[]) {
  const calls: string[] = [];
  const rpc = async (name: string, a: any) => { calls.push(name);   // C-1217-14: the review is reserved first
    if (name === 'd10_ai_review_continuation_open_v1') return { data: { id: 'row', status: 'open', ...a.p_row, claimed: true }, error: null };
    if (name === 'd10_ai_review_continuation_refused_v1') return { data: true, error: null };
    return { data: name === 'd10_ai_review_refused_translations_v1' ? rows : null, error: null }; };
  return { calls, rpc };
}
const card = () => ({ kind: 'expression', id: '1b0e6a4e-2f0e-4e57-9d3a-6c1d1a2f0001', jobId: '90358bc9-94f6-4fc3-98d3-c9298fb525db',
  lemma: 'sterk bøyning', pos: 'expression', selectedContext: context, diagnoseOnly: false } as any);
const answer = (example: string) => ({ lemma: 'sterk bøyning', translation_ua: ['сильне відмінювання'], translation_en: ['strong inflection'],
  sense_refs: [], example_nb: example, example_translation_ua: 'x', example_highlights_nb: ['sterk bøyning'], example_highlights_uk: ['x'] });
const translationRefusal = { id: 'c-1', path: 'g7', refusal_code: 'AI_POS_SENSE_REVIEW_REJECTED',
  translation_ua: ['сильне відмінювання'], translation_en: ['strong inflection'], sense_refs: [],
  review_evidence: { status: 'rejected', reason: `TRANSLATION_QUALITY_FAILED: ${REASON}`, checks: { translation_quality: { uk: false, en: true } } } };

async function reviewChunk(rows: unknown[], ans: unknown) {
  const { continuationStore } = await import('../ai-enrichment-worker/review-continuation.ts');
  const s = storeAnswering(rows);
  const c = card();
  const chunk = [{ candidate: c, missing: ['translation_ua', 'translation_en', 'example'], existingEnglishTranslation: null }];
  const f = withFetch(() => new Response('reviewer called', { status: 500 }));
  let reviews: Map<number, string | null>;
  try {
    reviews = await leased(W.reviewGeneratedChunk)(chunk as any, new Map([[0, ans as any]]),
      { out: new Set(), kept: new Map(), fresh: () => true, store: continuationStore(s.rpc as any), dryRun: false, attempt: 0,
        deadlineAt: Date.now() + 60000, claimToken: 'tok', errors: [] });
  } finally { f.restore(); }
  return { reviews: reviews!, c, reviewerCalls: f.calls.length, rpc: s.calls };
}

test('2a: the same refused translation with ANOTHER example is blocked without a reviewer call', async () => {
  const r = await reviewChunk([translationRefusal], answer('Verbet «finne» har sterk bøyning.'));
  assert.deepEqual(r.rpc, ['d10_ai_review_refused_translations_v1']);
  assert.equal(r.reviewerCalls, 0, 'no reviewer model call');
  assert.equal(r.reviews.get(0), 'AI_POS_SENSE_REVIEW_REJECTED');
  assert.match(String((r.c.qualityDiagnostic as any)?.reason), /^REPEATED_REFUSED_TRANSLATION/);
  assert.deepEqual((r.c.qualityDiagnostic as any)?.repeat_of_refused_translation, { continuation_id: 'c-1', path: 'g7' });
});

test('2b: nothing refused on the translation (an example-only refusal is not listed) -> the reviewer judges the answer', async () => {
  const r = await reviewChunk([], answer('Verbet «finne» har sterk bøyning.'));
  assert.ok(r.reviewerCalls > 0, 'the reviewer model is called');
  assert.doesNotMatch(String((r.c.qualityDiagnostic as any)?.reason ?? ''), /REPEATED_REFUSED_TRANSLATION/);
});

test('2c: a corrected translation is not blocked by the refusal of the old one', async () => {
  const r = await reviewChunk([translationRefusal], { ...answer('Verbet «finne» har sterk bøyning.'), translation_ua: ['сильне дієвідмінювання'] });
  assert.ok(r.reviewerCalls > 0);
  assert.notEqual((r.c.qualityDiagnostic as any)?.repeat_of_refused_translation?.continuation_id, 'c-1');
});
