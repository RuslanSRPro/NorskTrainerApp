// C-1207-20: G7 (reviewExistingTranslations) through two calls of one job. Call 1: the old translation reviewed together
// with the old example gets an example-only refusal; the translation-only review is deferred (a short timeout). Call 2
// continues the translation-only continuation: the old example is NOT sent to the model again and is NOT published as
// kept; the translation is reviewed alone and published alone. The refusal of exactly that example is kept (with-example
// identity and proposal), a later call of the job finds it.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-20-g7-example-refusal.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisReadFromTables } from './helpers/basis-read-from-tables.mts';   // C-1207-19 stage B

let model: ((body: any) => Promise<Response>) | null = null;
(globalThis as any).fetch = async (_u: any, init: any) => model ? model(JSON.parse(String(init?.body))) : Promise.reject(new Error('network call is forbidden'));
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'test-key', GEMINI_API_KEY: 'test-key' } as Record<string, string>)[k];
const W = await import('../ai-enrichment-worker/index.ts');
const { continuationStore, canonicalJson, sha256Hex } = await import('../ai-enrichment-worker/review-continuation.ts');

const TEXT = 'komme på avveie (i religiøs henseende); avvike fra den rette tro; jf. fare vill';
const oldContext = { basis: 'expression', definitions: [TEXT], sources: [{ provider: 'NAOB', slug: 'fare_1', anchor_id: '58063553', via: 'reference' }] };
const oldEvidence = { review: { reviewed_at: '2026-12-07T20:12:00.000Z', approved_proposal: { context: oldContext, answer: {} } } };
const today = JSON.stringify({ basis: 'expression', expression_id: 'e1', lemma: 'fare feil', pos: 'expression', definitions: [TEXT],
  examples: [], sources: [{ provider: 'NAOB', slug: 'fare_2', anchor_id: '58063553', via: 'reference' }], translation_constraints: [] });
const row = (lang: string, t: string) => ({ id: `r-${lang}`, language_code: lang, translation: t, source: 'ai_fallback',
  translation_type: 'expression_primary', translation_rank: 1, enrichment_evidence: oldEvidence, updated_at: '2026-12-07T20:12:05Z' });
const EX_NB = 'Han for feil i troen og forlot menigheten.', EX_UK = 'Він відступив від істинної віри й покинув громаду.';
const exampleRow = { id: 'x1', updated_at: '2026-12-07T20:12:05Z', example_text: EX_NB, translation_uk: EX_UK,
  enrichment_evidence: { example_highlights: { version: 1, nb: { text: EX_NB, fragments: ['for feil'] }, uk: { text: EX_UK, fragments: ['відступив від істинної віри'] } } } };
const verb = { headword: 'fare', pos_bases: ['verb'], anchors: ['58063553'], definitions: [] };
const facts = { 'old|fare_1|2026-12-07T20:12:00.000Z': { identity: verb, sha: '93d6c289def5' },
  'cur|fare_2': { identity: verb, sha: 'd6ec2a745ac0', native_anchors: ['58063553'] } };

// ---- an in-memory model of the continuation functions (incl. "opening supersedes another identity of the same card")
function store() {
  const rows: any[] = []; const now = () => Date.now();
  const live = (r: any) => r.status === 'open' || r.status === 'reviewed';
  const free = (r: any, t: string) => !r.claimed_until || r.claimed_until <= now() || r.claim_token === t;
  const view = (r: any, claimed: boolean) => ({ ...r, review_decision: null, claimed });
  const rpc = async (name: string, a: any): Promise<{ data: any; error: any }> => {
    const byId = () => rows.find(r => r.id === a.p_id);
    switch (name) {
      case 'd10_ai_review_continuation_reuse_v1': return { data: null, error: null };   // C-1215-03
      case 'd10_ai_review_continuation_find_v1': {
        const r = rows.filter(r => r.prefix_key === a.p_prefix_key && live(r)).at(-1);
        return { data: r ? view(r, !!r.claimed_until && r.claimed_until > now()) : null, error: null };
      }
      case 'd10_ai_review_continuation_claim_v1': { const r = byId();
        if (!r || !live(r) || !free(r, a.p_token)) return { data: false, error: null };
        r.claim_token = a.p_token; r.claimed_until = now() + a.p_ttl_s * 1000; return { data: true, error: null }; }
      case 'd10_ai_review_continuation_open_v1': {
        for (const o of rows) if (o.job_id === a.p_row.job_id && o.entity_id === a.p_row.entity_id && o.path === a.p_row.path &&
          o.prefix_key !== a.p_row.prefix_key && live(o) && free(o, a.p_token)) { o.status = 'superseded'; o.claim_token = null; o.claimed_until = null; }
        let r = rows.find(r => r.continuation_key === a.p_row.continuation_key);
        if (!r) { r = { id: `row${rows.length}`, status: 'open', timeout_count: 0, review_evidence: null, ...a.p_row }; rows.push(r); }
        const ok = live(r) && free(r, a.p_token);
        if (ok) { r.claim_token = a.p_token; r.claimed_until = now() + a.p_ttl_s * 1000; }
        return { data: view(r, ok), error: null };
      }
      case 'd10_ai_review_continuation_reviewed_v1': { const r = byId();
        if (!r || !live(r) || r.claim_token !== a.p_token) return { data: false, error: null };
        r.status = 'reviewed'; r.review_evidence = a.p_evidence; return { data: true, error: null }; }
      case 'd10_ai_review_continuation_release_v1': { const r = byId();
        if (!r || !live(r) || r.claim_token !== a.p_token) return { data: -1, error: null };
        r.claim_token = null; r.claimed_until = null; if (a.p_timed_out) r.timeout_count++; return { data: r.timeout_count, error: null }; }
      case 'd10_ai_review_continuation_refused_v1': { const r = byId();
        if (!r || !live(r) || r.claim_token !== a.p_token) return { data: false, error: null };
        r.status = 'closed'; r.refusal_code = a.p_code; r.review_evidence = a.p_evidence; r.claim_token = null; r.claimed_until = null;
        return { data: true, error: null }; }
      case 'd10_ai_review_continuation_close_v1': { const r = byId();
        if (!r || !live(r)) return { data: false, error: null };
        r.status = a.p_status; r.close_note = a.p_note; r.claim_token = null; r.claimed_until = null; return { data: true, error: null }; }
      case 'd10_ai_review_continuation_refusal_v1': {
        const r = rows.filter(r => r.prefix_key === a.p_prefix_key && r.proposal_sha === a.p_proposal_sha && r.refusal_code).at(-1);
        return { data: r ? { id: r.id, status: r.status, proposal_sha: r.proposal_sha, refusal_code: r.refusal_code, review_evidence: r.review_evidence } : null, error: null };
      }
      case 'd10_ai_review_continuation_confirm_v1': { const r = byId();
        return { data: !!r && r.status === 'reviewed' && r.claim_token === a.p_token && r.context_sha === a.p_context_sha, error: null }; }
      case 'd10_ai_review_continuation_supersede_stale_v1': return { data: 0, error: null };
      case 'd10_ai_review_refused_translations_v1': return { data: [], error: null };
    }
    return { data: null, error: { message: 'unknown ' + name } };
  };
  return { rows, rpc };
}

function client(db: ReturnType<typeof store>, published: any[]) {
  const q = (table: string) => {
    const b: any = { select: () => b, eq: () => b, in: () => b, limit: () => b, order: () => b, is: () => b, not: () => b,
      then: (res: any) => res({ data: table === 'entity_translations' ? [row('uk', 'відступити від істинної віри'), row('en', 'stray from the true faith')]
        : table === 'entity_examples' ? [exampleRow] : [], error: null }) };
    for (const m of ['insert', 'update', 'upsert', 'delete']) b[m] = () => { throw new Error(`direct write to ${table}`); };
    return b;
  };
  return { from: q, rpc: async (name: string, args: any) => {
    if (name === 'd10_naob_basis_identity_v1') return { data: facts, error: null };
    if (name === 'd10_basis_read_v1' && args.p_kind === 'card_ai_content') return basisReadFromTables(q, args);   // C-1207-19 stage B
    if (name === 'd10_basis_read_v1') return { data: { rows: args.p_kind === 'expression_row' ? [{ id: 'e1', lemma: 'fare feil',
      raw_sources: {}, verification_evidence: {} }] : args.p_kind === 'card_content' ? [{ translations: [], examples: [] }] : [], fp: 'fp-' + args.p_kind }, error: null };
    if (name === 'd10_publish_expression_guarded_v1') { published.push(args); return { data: { ok: true }, error: null }; }
    if (name.startsWith('d10_ai_review_')) return db.rpc(name, args);
    return { data: null, error: null };
  } } as any;
}

const yes = { index: 0, sense_ref: '', uk_supported: true, uk_well_formed: true, en_supported: true, same_sense: true, reason: '' };
const verdict = (exampleOk: boolean) => ({ ref: 0, lemma: 'fare feil', meaning_uk: true, meaning_en: true, natural_uk: true,
  example_sense: exampleOk, example_translation: exampleOk, target_realized: true, form_supported: true, highlights: true,
  highlights_nb: true, highlights_uk: true, reason: exampleOk ? '' : 'the example shows another sense',
  translation_reason: '', example_reason: exampleOk ? '' : 'the example shows another sense', uk_scope_supported: true,
  en_scope_supported: true, uk_well_formed: true, same_selected_sense: true, quality_reason: '', translation_pairs: [yes] });
const answer = (items: unknown[]) => new Response(JSON.stringify({ status: 'completed', usage: {},
  output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items }) }] }] }));

async function g7Call(db: ReturnType<typeof store>, onModel: (withExample: boolean) => Response | Promise<Response>) {
  const published: any[] = []; const seen: boolean[] = [];
  const sb = client(db, published);
  const c: any = { kind: 'expression', id: 'e1', jobId: 'job-1', lemma: 'fare feil', pos: 'expression', revalidateAi: true,
    diagnoseOnly: false, selectedContext: today };
  const clone: any = { ...c };   // the basis as the loader reads it (C-1207-18 re-read, C-1207-19 manifest)
  await W.loadExpressionContext(sb, clone);
  c.basisManifest = clone.basisManifest;
  c.basisSha = await sha256Hex(canonicalJson(JSON.parse(clone.selectedContext)));
  model = async (body) => { const withExample = String(body.input).includes(EX_NB); seen.push(withExample); return onModel(withExample); };
  const errors: any[] = []; const processed: any[] = [];
  try {
    await leased(W.reviewExistingTranslations)(sb, [{ candidate: c, missing: ['translation_ua', 'translation_en', 'example'], needsReview: [],
      existingEnglishTranslation: null }] as any, processed, errors,
      { store: continuationStore(db.rpc), claimToken: 'tok-' + Math.random(), deadlineAt: Date.now() + 60000, dryRun: false });
  } finally { model = null; }
  return { c, errors, processed, published, seen };
}

test('call 1: example-only refusal kept for that example; the translation-only review deferred -> its continuation open', async () => {
  const db = store();
  const r = await g7Call(db, (withExample) => {
    if (withExample) return answer([verdict(false)]);
    const e = new Error('The signal has been aborted'); e.name = 'TimeoutError'; throw e;
  });
  assert.deepEqual(r.seen, [true, false], 'with the example first, then the translation alone');
  assert.equal(r.published.length, 0, 'nothing published');
  const refused = db.rows.find(x => x.refusal_code);
  assert.ok(refused, JSON.stringify(db.rows.map(x => [x.status, x.missing, x.refusal_code])));
  assert.equal(refused.refusal_code, 'AI_EXAMPLE_REVIEW_REJECTED');
  assert.deepEqual([...refused.missing].sort(), ['example', 'translation_en', 'translation_ua']);
  assert.equal(refused.review_evidence.example_refusal, true);
  const open = db.rows.find(x => x.status === 'open');
  assert.deepEqual([...open.missing].sort(), ['translation_en', 'translation_ua']);
  assert.equal(open.proposal.example_nb, undefined);
  assert.ok(r.errors.some(e => /AI_REVIEW_DEFERRED/.test(String(e.error))), JSON.stringify(r.errors).slice(0, 400));
});

test('call 2: the translation-only continuation goes on; the old example is not sent again and not published as kept', async () => {
  const db = store();
  await g7Call(db, (withExample) => {
    if (withExample) return answer([verdict(false)]);
    const e = new Error('The signal has been aborted'); e.name = 'TimeoutError'; throw e;
  });
  const openId = db.rows.find(x => x.status === 'open').id;
  const r = await g7Call(db, (withExample) => {
    if (withExample) return answer([verdict(true)]);   // a lenient second verdict must never be asked
    return answer([verdict(true)]);
  });
  assert.deepEqual(r.seen, [false], 'only the translation alone was reviewed');
  assert.equal(r.published.length, 1, JSON.stringify(r.errors).slice(0, 600));
  assert.equal(r.published[0].p_example, null, 'no example published');
  assert.equal(r.published[0].p_variant, 'v3', 'translations alone');
  assert.equal(r.published[0].p_continuation?.id, openId, 'published from the translation-only continuation');
  assert.ok(!r.processed.some(p => p.kept_existing_example), 'the old example is not kept');
  assert.equal(db.rows.find(x => x.refusal_code)?.status, 'closed', 'the example refusal stays');
  assert.equal(db.rows.filter(x => x.status === 'superseded').length, 0, 'nothing was replaced by a wider identity');
});

test('a repaired example (other highlights) is another proposal: it may be reviewed again; the refused one may not', async () => {
  const db = store();
  await g7Call(db, (withExample) => {
    if (withExample) return answer([verdict(false)]);
    const e = new Error('The signal has been aborted'); e.name = 'TimeoutError'; throw e;
  });
  const saved = exampleRow.enrichment_evidence.example_highlights.uk.fragments;
  exampleRow.enrichment_evidence.example_highlights.uk.fragments = ['відступив'];   // the highlights repaired
  try {
    const r = await g7Call(db, () => answer([verdict(true)]));
    assert.deepEqual(r.seen, [true], 'the repaired example goes to the review with the translation');
    assert.equal(r.published.length, 1, JSON.stringify(r.errors).slice(0, 400));
  } finally { exampleRow.enrichment_evidence.example_highlights.uk.fragments = saved; }
});
