// C-1207-12: class 2 end to end against the REAL database functions (PostgreSQL 16 with the continuation migrations
// C-1207-08 / -10 and d10_ai_review_refused_translations_v1 of C-1207-11): a refusal is kept by the real settle step
// (path g7, as for «sterk bøyning»), then the generation answer with the same translation and another example goes
// through the real review step. Needs a local database: C120712_PG_DB=<db> (psql as postgres); skipped otherwise.
// Run: C120712_PG_DB=c12 node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-12-class2-pg.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

const DB = process.env.C120712_PG_DB;
let current: ((u: any, init: any) => Promise<Response>) | null = null;
(globalThis as any).fetch = (u: any, init: any) => current ? current(u, init) : Promise.reject(new Error('network call is forbidden in this test'));
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'test-key', GEMINI_API_KEY: 'test-key' } as Record<string, string>)[k];
const W = await import('../ai-enrichment-worker/index.ts');
const { continuationStore } = await import('../ai-enrichment-worker/review-continuation.ts');
const { settleContinuations } = await import('../ai-enrichment-worker/review-continuation-flow.ts');

const lit = (v: unknown): string => v === null || v === undefined ? 'NULL' : typeof v === 'number' || typeof v === 'boolean' ? String(v)
  : typeof v === 'string' ? `'${v.replace(/'/g, "''")}'` : `'${JSON.stringify(v).replace(/'/g, "''")}'::jsonb`;
const rpc = async (name: string, args: Record<string, unknown>) => {
  const sql = `SELECT coalesce(to_jsonb(public.${name}(${Object.entries(args).map(([k, v]) => `${k} => ${lit(v)}`).join(', ')})), 'null'::jsonb)`;
  try {
    const out = execFileSync('sudo', ['-u', 'postgres', 'psql', '-d', DB!, '-Atq', '-v', 'ON_ERROR_STOP=1', '-c', sql], { encoding: 'utf8' });
    return { data: JSON.parse(out.trim()), error: null };
  } catch (e: any) { return { data: null, error: { message: String(e.stderr ?? e) } }; }
};
const store = continuationStore(rpc as any);
const reviewer = () => { const calls: string[] = []; current = async (u) => { calls.push(String(u)); return new Response('reviewer called', { status: 500 }); };
  return calls; };

const REASON = 'uk «сильне відмінювання» names noun declension; for verbs the Ukrainian term is «сильне дієвідмінювання»';
const context = JSON.stringify({ basis: 'expression', expression_id: 'e-sb', lemma: 'sterk bøyning', pos: 'expression',
  definitions: ['bøyning av verb med vokalskifte i stammen'], examples: [], sources: [{ provider: 'Ordbokene', dictionary: 'bm', article_id: '105467' }],
  translation_constraints: ['Translate the whole expression in its attested sense, not its individual words.'] });
const job = '90358bc9-94f6-4fc3-98d3-c9298fb525db';
const card = (id: string) => ({ kind: 'expression', id, jobId: job, lemma: 'sterk bøyning', pos: 'expression', selectedContext: context,
  diagnoseOnly: false } as any);
const oldPair = { lemma: 'sterk bøyning', kept_translation: true, sense_refs: [], translation_ua: ['сильне відмінювання'], translation_en: ['strong inflection'] };
const generated = { lemma: 'sterk bøyning', translation_ua: ['сильне відмінювання'], translation_en: ['strong inflection'], sense_refs: [],
  example_nb: 'Verbet «finne» har sterk bøyning.', example_translation_ua: 'Дієслово «finne» має сильне відмінювання.',
  example_highlights_nb: ['sterk bøyning'], example_highlights_uk: ['сильне відмінювання'] };

// G7 refusal kept by the real settle step (risky: the re-check of an old translation)
async function keepG7Refusal(id: string, code: string, evidence: unknown) {
  const errors: any[] = [];
  await settleContinuations(store, crypto.randomUUID(), [{ ref: 0, candidate: card(id), path: 'g7', missing: ['translation_ua', 'translation_en'],
    proposal: oldPair, risky: true, decision: code, kept: undefined, refusalEvidence: evidence } as any], errors);
  assert.deepEqual(errors, []);
}
async function reviewGenerated(id: string) {
  const c = card(id);
  const calls = reviewer();
  try {
    const reviews = await W.reviewGeneratedChunk([{ candidate: c, missing: ['translation_ua', 'translation_en', 'example'], existingEnglishTranslation: null }] as any,
      new Map([[0, generated as any]]), { out: new Set(), kept: new Map(), fresh: () => true, store, dryRun: false, attempt: 0, deadlineAt: Date.now() + 60000 });
    return { decision: reviews.get(0), c, reviewerCalls: calls.length };
  } finally { current = null; }
}

test('PG: a translation refusal kept by G7 blocks the same translation with another example, without a reviewer call', { skip: !DB }, async () => {
  const id = crypto.randomUUID();
  await keepG7Refusal(id, 'AI_POS_SENSE_REVIEW_REJECTED', { status: 'rejected', reason: `TRANSLATION_QUALITY_FAILED: ${REASON}`,
    checks: { translation_quality: { uk: false, en: true, reason: REASON } } });
  const r = await reviewGenerated(id);
  assert.equal(r.reviewerCalls, 0);
  assert.equal(r.decision, 'AI_POS_SENSE_REVIEW_REJECTED');
  assert.match(String(r.c.qualityDiagnostic?.reason), /^REPEATED_REFUSED_TRANSLATION/);
});

test('PG: an example-only refusal (AI_EXAMPLE_REVIEW_REJECTED) creates no block', { skip: !DB }, async () => {
  const id = crypto.randomUUID();
  await keepG7Refusal(id, 'AI_EXAMPLE_REVIEW_REJECTED', { status: 'rejected', reason: 'EXAMPLE_SENSE_FAILED: the example uses another sense',
    checks: { translation_quality: { uk: true, en: true } } });
  const r = await reviewGenerated(id);
  assert.ok(r.reviewerCalls > 0, 'the reviewer judges the answer');
  assert.doesNotMatch(String(r.c.qualityDiagnostic?.reason ?? ''), /REPEATED_REFUSED_TRANSLATION/);
});

test('PG: a semantic refusal whose evidence names only the example / highlights creates no block', { skip: !DB }, async () => {
  const id = crypto.randomUUID();
  await keepG7Refusal(id, 'AI_POS_SENSE_REVIEW_REJECTED', { status: 'rejected', reason: 'HIGHLIGHTS_INVALID: the Ukrainian highlight is not in the sentence',
    checks: { translation_quality: { uk: true, en: true, pair: true } } });
  const r = await reviewGenerated(id);
  assert.ok(r.reviewerCalls > 0);
});

test('PG: the refusal kept in another job does not block', { skip: !DB }, async () => {
  const id = crypto.randomUUID();
  await keepG7Refusal(id, 'AI_POS_SENSE_REVIEW_REJECTED', { status: 'rejected', reason: `TRANSLATION_QUALITY_FAILED: ${REASON}`,
    checks: { translation_quality: { uk: false } } });
  const c = card(id); c.jobId = crypto.randomUUID();
  const calls = reviewer();
  try {
    await W.reviewGeneratedChunk([{ candidate: c, missing: ['translation_ua', 'translation_en', 'example'], existingEnglishTranslation: null }] as any,
      new Map([[0, generated as any]]), { out: new Set(), kept: new Map(), fresh: () => true, store, dryRun: false, attempt: 0, deadlineAt: Date.now() + 60000 });
  } finally { current = null; }
  assert.ok(calls.length > 0, 'another job: reviewed');
});
