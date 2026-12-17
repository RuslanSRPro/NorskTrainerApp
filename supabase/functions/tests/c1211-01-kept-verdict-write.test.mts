// C-1211-01: a kept (approved) G7 verdict of an expression whose publication failed.
//  - The verdict is read back from the continuation table (jsonb: PostgreSQL keeps the keys in its own order); its
//    approved context is compared by content, so the order of the keys never refuses it (sette på glid 10.12:
//    G7_KEEP_WRITE_FAILED: AI_EXPRESSION_REVIEW_REQUIRED with the same context).
//  - A failed publication ends the item in this call: never a new generation in the same call. A technical failure is
//    a deferral and the verdict is given back with our token and published in the next call WITHOUT a model call; a
//    basis change closes the verdict (superseded); any other failure is the item's own error.
// The in-memory store below is the one of c1207-20 with one change: what it keeps passes through jsonb() first.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1211-01-kept-verdict-write.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisReadFromTables } from './helpers/basis-read-from-tables.mts';

let model: ((body: any) => Promise<Response>) | null = null;
(globalThis as any).fetch = async (_u: any, init: any) => model ? model(JSON.parse(String(init?.body))) : Promise.reject(new Error('network call is forbidden'));
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'test-key', GEMINI_API_KEY: 'test-key' } as Record<string, string>)[k];
const W = await import('../ai-enrichment-worker/index.ts');
const { continuationStore, canonicalJson, sha256Hex } = await import('../ai-enrichment-worker/review-continuation.ts');
const { isResidueRetryable } = await import('../_shared/d10-enrichment-residue-policy.ts');

// jsonb as PostgreSQL stores it: object keys shorter first, then by their bytes; arrays keep their order
function jsonb(v: any): any {
  if (Array.isArray(v)) return v.map(jsonb);
  if (v && typeof v === 'object') {
    const keys = Object.keys(v).filter((k) => v[k] !== undefined).sort((a, b) => a.length - b.length || (a < b ? -1 : a > b ? 1 : 0));
    return Object.fromEntries(keys.map((k) => [k, jsonb(v[k])]));
  }
  return v;
}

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
        if (!r) { r = { id: `row${rows.length}`, status: 'open', timeout_count: 0, review_evidence: null, ...jsonb(a.p_row) }; rows.push(r); }
        const ok = live(r) && free(r, a.p_token);
        if (ok) { r.claim_token = a.p_token; r.claimed_until = now() + a.p_ttl_s * 1000; }
        return { data: view(r, ok), error: null };
      }
      case 'd10_ai_review_continuation_reviewed_v1': { const r = byId();
        if (!r || !live(r) || r.claim_token !== a.p_token) return { data: false, error: null };
        r.status = 'reviewed'; r.review_evidence = jsonb(a.p_evidence); return { data: true, error: null }; }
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

function client(db: ReturnType<typeof store>, published: any[], publish: (args: any) => { data: any; error: any }, kind = 'expression', fields = ['translation_ua', 'translation_en']) {
  const q = (table: string) => {
    const b: any = { select: () => b, eq: () => b, in: () => b, limit: () => b, order: () => b, is: () => b, not: () => b, maybeSingle: async () => ({ data: { lexeme_id: 'card-e1' }, error: null }),
      then: (res: any) => res({ data: table === 'entity_translations' ? [row('uk', 'відступити від істинної віри'), row('en', 'stray from the true faith')].map(r => ({ ...r, translation_type: kind === 'lexeme' ? 'primary' : r.translation_type, source: fields.includes(r.language_code === 'uk' ? 'translation_ua' : 'translation_en') ? 'ai_fallback' : 'lexin' }))
        : table === 'entity_examples' ? [exampleRow] : [], error: null }) };
    for (const m of ['insert', 'update', 'upsert', 'delete']) b[m] = () => { throw new Error(`direct write to ${table}`); };
    return b;
  };
  return { from: q, rpc: async (name: string, args: any) => {
    if (name === 'd10_naob_basis_identity_v1') return { data: facts, error: null };
    if (name === 'd10_basis_read_v1' && args.p_kind === 'card_translation_basis') return { data: { rows: [{ language_code: 'uk', value: 'відступити від істинної віри', source: 'lexin' }, { language_code: 'en', value: 'stray from the true faith', source: 'lexin' }], fp: 'retained' }, error: null };
    if (name === 'd10_basis_read_v1' && args.p_kind === 'card_ai_content') return basisReadFromTables(q, args);   // C-1207-19 stage B
    if (name === 'd10_basis_read_v1') return { data: { rows: args.p_kind === 'expression_row' ? [{ id: 'e1', lemma: 'fare feil',
      raw_sources: {}, verification_evidence: {} }] : args.p_kind === 'card_content' ? [{ translations: [], examples: [] }] : [], fp: 'fp-' + args.p_kind }, error: null };
    if (name === 'd10_publish_expression_guarded_v1' || name === 'd10_publish_word_guarded_v1' || name === 'd10_publish_word_owned_v1') { published.push(args); return publish(args); }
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

const ok = () => ({ data: { ok: true }, error: null });
async function g7Call(db: ReturnType<typeof store>, publish: (args: any) => { data: any; error: any }, preparationFails = false, fields = ['translation_ua', 'translation_en', 'example'], kind = 'expression', rejected = false, peer = false, rejectExample = false, configure?: (sb: any) => void, senses?: any[]) {
  const published: any[] = []; let calls = 0;
  const sb = client(db, published, publish, kind, fields);
  configure?.(sb);
  const c: any = { kind: 'expression', id: 'e1', jobId: 'job-1', lemma: 'fare feil', pos: 'expression', revalidateAi: true,
    diagnoseOnly: false, selectedContext: today };
  if (kind === 'lexeme') { c.kind = 'lexeme'; c.pos = 'verb'; c.lemma = 'fare'; c.homographSiblings = []; c.selectedContext = JSON.stringify({ dictionary: 'bm', article_id: 123, lemma: 'fare', pos: 'verb', definitions: [TEXT], examples: [] }); }
  if (senses) c.selectedContext = JSON.stringify({ ...JSON.parse(c.selectedContext), senses });
  const clone: any = { ...c };
  if (kind === 'expression') await W.loadExpressionContext(sb, clone);
  c.basisManifest = clone.basisManifest ?? [{ kind: 'word_row', args: { lexeme_id: c.id }, fp: 'word' }];
  c.basisSha = await sha256Hex(canonicalJson(JSON.parse(clone.selectedContext)));
  if (preparationFails) {
    const rpc = sb.rpc;
    sb.rpc = async (name: string, args: any) => name === 'd10_basis_read_v1' && args.p_kind === 'card_ai_content' && args.p_args?.expression_id !== 'e2'
      ? { data: null, error: { message: 'injected source read failure' } } : rpc(name, args);
  }
  model = async (body) => {
    calls++;
    if (rejectExample && String(body.input).includes(EX_NB)) return answer([verdict(false)]);
    if (kind === 'lexeme') return new Response(JSON.stringify({ candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify([
      { ref: 0, lemma: 'fare', pos: 'verb', translation_supported: !rejected, supported: !rejected,
        example_supported: true, language_pair_supported: true, uk_well_formed: true, uk_scope_supported: true,
        en_scope_supported: true, same_selected_sense: true, target_realized: true, form_supported: true,
        highlights_supported: true, highlights_nb: true, highlights_uk: true,
        reason: rejected ? 'wrong meaning' : '', translation_reason: rejected ? 'wrong meaning' : '',
        translation_pairs: [{ ...yes, sense_ref:senses?.[0]?.sense_id ?? '', uk_supported: !rejected, en_supported: !rejected }] }
    ]) }] } }] }));
    return answer([{ ...verdict(true), translation_pairs:[{...yes,sense_ref:senses?.[0]?.ref ?? ""}], ...(rejected ? { meaning_uk: false, meaning_en: false,
      translation_pairs: [{ ...yes, uk_supported: false, en_supported: false }], reason: 'wrong meaning' } : {}) }]);
  };
  const errors: any[] = []; const processed: any[] = [];
  const other = peer ? { ...c, id: 'e2', jobId: undefined, basisManifest: [...c.basisManifest], selectedContext: JSON.stringify({ ...JSON.parse(c.selectedContext), expression_id: 'e2' }) } : null;
  const pending: any[] = [{ candidate: c, missing: fields, needsReview: [], existingEnglishTranslation: null }];
  if (other) pending.push({ candidate: other, missing: fields, needsReview: [], existingEnglishTranslation: null });
  try {
    await leased(W.reviewExistingTranslations)(sb, pending as any, processed, errors,
      { store: continuationStore(db.rpc), claimToken: 'tok-' + Math.random(), deadlineAt: Date.now() + 60000, dryRun: false });
  } finally { model = null; }
  return { c, other, errors, processed, published, calls };
}
const failure = (message: string) => () => ({ data: null, error: { message } });
const text = (errors: any[]) => JSON.stringify(errors).slice(0, 600);

test('the store really reorders: a verdict read back has another key order than the context the worker built', async () => {
  const db = store();
  const r = await g7Call(db, failure('connection reset by peer'));
  const row = db.rows.find((x) => x.status === 'reviewed');
  assert.ok(row, JSON.stringify(db.rows.map((x) => x.status)));
  const back = row.review_evidence.approved_proposal.context;
  assert.notEqual(JSON.stringify(back), r.c.selectedContext, 'key order differs');
  assert.equal(canonicalJson(back), canonicalJson(JSON.parse(r.c.selectedContext)), 'content is the same');
});

test('call 1 fails for a technical reason, call 2 publishes the same proposal: zero extra model calls', async () => {
  const db = store();
  const first = await g7Call(db, failure('connection reset by peer'));
  assert.equal(first.calls, 1, 'one review in call 1: ' + text(first.errors));
  assert.equal(first.published.length, 1, 'the publication was tried once');
  assert.equal(first.c.reviewDeferred, true, 'the item left the call: no new generation of it here');
  assert.ok(first.errors.some((e) => /^AI_REVIEW_DEFERRED: error/.test(String(e.error))), text(first.errors));
  assert.ok(!first.errors.some((e) => /G7_KEEP_WRITE_FAILED/.test(String(e.error))), text(first.errors));
  assert.equal(isResidueRetryable(200, { errors: first.errors }), true, 'retried');
  const row = db.rows.find((x) => x.status === 'reviewed');
  assert.ok(row && row.claim_token === null && row.claimed_until === null, 'the verdict kept and given back with our token');
  const proposalSha = row.proposal_sha;

  const second = await g7Call(db, ok);
  assert.equal(second.calls, 0, 'no model call in call 2');
  assert.equal(second.published.length, 1, text(second.errors));
  assert.equal(second.published[0].p_continuation?.id, row.id, 'published from the same continuation');
  assert.equal(db.rows.find((x) => x.id === row.id).proposal_sha, proposalSha, 'the same proposal');
  assert.ok(!second.errors.some((e) => /G7_KEEP_WRITE_FAILED|AI_EXPRESSION_REVIEW_REQUIRED/.test(String(e.error))), text(second.errors));
  assert.ok(second.processed.some((p) => p.kept_existing_translation), 'written as kept');
});

test('a basis change at the publication: the verdict is superseded, the item leaves the call, no extra model call', async () => {
  const db = store();
  const r = await g7Call(db, failure('AI_BASIS_CHANGED: word_row'));
  assert.equal(r.calls, 1);
  assert.equal(r.c.reviewDeferred, true);
  assert.ok(r.errors.some((e) => /AI_REVIEW_DEFERRED: error/.test(String(e.error))), text(r.errors));
  assert.ok(db.rows.some((x) => x.status === 'superseded'), JSON.stringify(db.rows.map((x) => x.status)));
  assert.ok(!db.rows.some((x) => x.status === 'reviewed'), 'no verdict left to reuse');
});

test('any other failure: the item\'s own error, it leaves the call, the verdict given back with our token', async () => {
  const db = store();
  const r = await g7Call(db, failure('new row violates check constraint "x"'));
  assert.equal(r.calls, 1);
  assert.equal(r.c.reviewDeferred, true, 'no new generation in this call');
  assert.ok(r.errors.some((e) => /^G7_KEEP_WRITE_FAILED: /.test(String(e.error))), text(r.errors));
  const row = db.rows.find((x) => x.status === 'reviewed');
  assert.ok(row && row.claim_token === null, 'given back, not closed');
});

// C-1212-01: a source read failure belongs to this item and must never authorize regeneration.
test('failed preparation defers the item before any review or publication', async () => {
  const r = await g7Call(store(), ok, true);
  assert.equal(r.c.reviewDeferred, true);
  assert.equal(r.calls, 0);
  assert.equal(r.published.length, 0);
  assert.equal(r.c.g7Old, undefined);
  assert.ok(r.errors.some(e => String(e.error).startsWith('AI_REVIEW_DEFERRED: error')));
});

for (const field of ['translation_ua', 'translation_en']) test(`single-language G7 preserves the accepted ${field} and writes that language only`, async () => {
  const r = await g7Call(store(), ok, false, [field]);
  assert.equal(r.calls, 1, text(r.errors));
  assert.ok(r.processed.some(x => x.kept_existing_translation), text(r.errors));
  assert.equal(r.published.length, 1, text(r.errors));
  const pub = r.published[0];
  assert.equal(pub.p_variant, 'v5', JSON.stringify(pub));
  const payload = pub.p_translations;
  assert.ok(Array.isArray(payload) && payload.length > 0, JSON.stringify(pub));
  assert.ok(payload.every((x: any) => x.language_code === (field === 'translation_ua' ? 'uk' : 'en')), JSON.stringify(payload));
});

for (const field of ['translation_ua', 'translation_en']) test(`word G7 keeps only requested ${field}`, async () => {
  const r = await g7Call(store(), ok, false, [field], 'lexeme');
  assert.equal(r.calls, 1, text(r.errors));
  assert.ok(r.processed.some(x => x.kept_existing_translation), text(r.errors));
  assert.equal(r.published.length, 1, text(r.errors));
  const rows = r.published[0].p_actions.translations.rows;
  assert.ok(rows.length > 0);
  assert.ok(rows.every((x: any) => x.language_code === (field === 'translation_ua' ? 'uk' : 'en')));
});
for (const kind of ['lexeme', 'expression']) test(`${kind}: a single-language semantic refusal is retained for regeneration`, async () => {
  const r = await g7Call(store(), ok, false, ['translation_en'], kind, true);
  assert.equal(r.calls, 1, text(r.errors));
  assert.equal(r.published.length, 0);
  assert.ok(r.c.g7Old, text(r.errors));
  assert.equal(r.c.reviewDeferred, undefined);
  assert.ok(r.c.g7Old.rows.every((x: any) => x.language_code === 'en'));
});

test('mixed G7 batch: failed preparation of one item leaves the neighbour able to publish', async () => {
  const r = await g7Call(store(), ok, true, ['translation_ua', 'translation_en'], 'expression', false, true);
  assert.equal(r.c.reviewDeferred, true);
  assert.ok(!r.other?.reviewDeferred, text(r.errors));
  assert.equal(r.published.length, 1, text(r.errors));
  assert.ok(r.processed.some(x => x.id === 'e2' && x.kept_existing_translation), text(r.errors));
  assert.ok(r.errors.every(x => x.id === 'e1'), text(r.errors));
});

// C-1212-03: a required continuation can never degrade to an unowned write.
for (const mode of ['busy', 'open-error', 'lost', 'review-error']) test('G7 blocks publication on ' + mode, async () => {
  const db = store();
  const rpc = db.rpc;
  db.rpc = async (name, args) => {
    if (name.endsWith('_open_v1')) {
      if (mode === 'open-error') return failure('open unavailable')();
      if (mode === 'busy') return { data: { id: 'other', claimed: false }, error: null };
    }
    if (name.endsWith('_reviewed_v1')) {
      if (mode === 'lost') return { data: false, error: null };
      if (mode === 'review-error') return failure('save unavailable')();
    }
    return rpc(name, args);
  };
  const r = await g7Call(db, ok, false, ['translation_ua', 'translation_en']);
  // C-1217-14: the review is reserved first - held by another call or not reservable = nothing is paid (it was one paid review)
  assert.equal(r.calls, mode === 'busy' || mode === 'open-error' ? 0 : 1);
  assert.equal(r.published.length, 0);
  assert.equal(r.c.reviewDeferred, true);
  assert.match(text(r.errors), /AI_REVIEW_DEFERRED/);
  assert.equal(r.c.g7Old, undefined);
  assert.equal(r.processed.length, 0);
});

for (const fields of [['translation_ua'], ['translation_en'], ['translation_ua', 'translation_en']]) {
  test('G7 reuses translation refusal after example refusal: ' + fields.join('+'), async () => {
    const db = store();
    const first = await g7Call(db, ok, false, [...fields, 'example'], 'expression', true, false, true);
    assert.equal(first.calls, 2);
    assert.equal(first.c.g7Old.code, 'AI_POS_SENSE_REVIEW_REJECTED');
    assert.equal(first.published.length, 0);
    const next = await g7Call(db, ok, false, [...fields, 'example']);
    assert.equal(next.calls, 0);
    assert.equal(next.published.length, 0);
    assert.equal(next.c.g7Old.code, first.c.g7Old.code);
    assert.equal(next.c.g7Old.reason, first.c.g7Old.reason);
    assert.equal(next.c.g7Old.rows.length, fields.length);
  });
}

test('G7 defers on unavailable refusal history before calling the model', async () => {
  const db = store();
  const rpc = db.rpc;
  db.rpc = async (name, args) => name.endsWith('_refusal_v1') ? failure('history unavailable')() : rpc(name, args);
  const r = await g7Call(db, ok);
  assert.equal(r.calls, 0);
  assert.equal(r.published.length, 0);
  assert.equal(r.c.reviewDeferred, true);
  assert.match(text(r.errors), /AI_REVIEW_DEFERRED/);
});

test('G7 lost acknowledgement after storing verdict: next call publishes it without review', async () => {
  const db = store();
  const rpc = db.rpc;
  let lost = true;
  db.rpc = async (name, args) => {
    const result = await rpc(name, args);
    if (lost && name.endsWith('_reviewed_v1')) {   // C-1217-14: the verdict is written at once and confirmed before the publication: both answers are lost
      return failure('lost acknowledgement')();
    }
    return result;
  };
  const first = await g7Call(db, ok);
  lost = false;
  assert.equal(first.published.length, 0);
  assert.equal(first.c.reviewDeferred, true);
  assert.equal(db.rows[0].status, 'reviewed');
  assert.equal(db.rows[0].claim_token, null);
  assert.equal(db.rows[0].timeout_count, 0);
  const next = await g7Call(db, ok);
  assert.equal(next.calls, 0);
  assert.equal(next.published.length, 1);
  assert.equal(next.published[0].p_continuation.id, db.rows[0].id);
});

test('generation: only the unclaimed risky item waits, ordinary path stays independent', async () => {
  const { settleContinuations } = await import('../ai-enrichment-worker/review-continuation-flow.ts');
  const db = store();
  const rpc = db.rpc;
  const journal = continuationStore(async (name, args) =>
    name.endsWith('_open_v1') && (args.p_row as { entity_id: string }).entity_id === 'busy'
      ? { data: { id: 'held', claimed: false }, error: null } : rpc(name, args));
  const errors: any[] = [];
  const result = await settleContinuations(journal, 'owner', ['busy', 'free', 'ordinary'].map((id, ref) => ({
    ref, candidate: { kind: 'expression', jobId: 'job-1', id, lemma: 'fare feil', selectedContext: today, qualityReview: {} },
    path: 'generation' as const, missing: ['translation_ua'], proposal: { translation_ua: ['помилитися'] },
    risky: id !== 'ordinary', decision: null,
  })), errors);
  assert.deepEqual([...result.out], [0]);
  assert.deepEqual([...result.accepted.keys()], [1]);
  assert.deepEqual(errors.map(e => e.id), ['busy']);
});

// C-1212-04: exercise both example steps and the queue handed to generation.
async function exampleQueueProbe(mode: string) {
  const sb = client(store(), [], ok);
  const rpc = sb.rpc;
  let reads = 0, writes = 0, calls = 0;
  sb.rpc = async (name: string, args: any) => {
    if (args.p_kind === 'card_translation_basis') {
      reads++;
      if (mode === 'anchor' || (mode === 'basis' && reads === 2)) return failure('read timeout')();
      if (mode === 'empty') return { data: { rows: [], fp: 'empty' }, error: null };
    }
    return rpc(name, args);
  };
  sb.from = () => {
    const b: any = { maybeSingle: async () => ({ data: { lexeme_id: 'card-e1' }, error: null }),
      select: () => b, eq: () => b, update: () => { writes++; return b; },
      then: (resolve: any, reject: any) => mode === 'throw' ? reject(new Error('write timeout')) :
        resolve(mode === 'error' ? failure('write failed')() :
          { data: mode === 'zero' ? [] : [{ id: mode === 'wrong' ? 'other' : 'x1' }], error: null }) };
    return b;
  };
  const c: any = { kind: 'expression', id: 'e1', jobId: 'job', lemma: 'fare feil', pos: 'expression',
    selectedContext: today, basisManifest: [], exampleCandidates: [{ id: 'x1', example_nb: EX_NB, translation_uk: EX_UK, evidence: {} }] };
  const item = { candidate: c, missing: ['example'], needsReview: [], existingEnglishTranslation: null };
  const peer = { ...item, candidate: { ...c, id: 'peer' }, missing: ['translation_ua'] };
  const pending = [item, peer], processed: any[] = [], errors: any[] = [];
  model = async () => { calls++; return answer([{ ...verdict(mode !== 'refused'), translation_pairs: [] }]); };
  try { await W.prepareExampleQueue(sb, pending, processed, errors); } finally { model = null; }
  assert.ok(pending.includes(peer));
  return { pending, item, processed, errors, calls, reads, writes };
}

for (const mode of ['anchor', 'basis', 'zero', 'wrong', 'error', 'throw']) {
  test('example queue defers only affected card: ' + mode, async () => {
    const r = await exampleQueueProbe(mode);
    assert.equal(r.processed.length, 0);
    assert.equal(r.item.candidate.reviewDeferred, true);
    assert.deepEqual(r.item.missing, ['example']);
    assert.equal(r.pending.length, 1);
    assert.equal(r.errors.length, 1);
    assert.equal(r.errors[0].id, 'e1');
    assert.match(r.errors[0].error, /AI_REVIEW_DEFERRED/);
    if (mode === 'anchor' || mode === 'basis') {
      assert.equal(r.calls, 0);
      assert.equal(r.writes, 0);
      assert.equal(r.reads, mode === 'anchor' ? 1 : 2);
    }
  });
}

test('confirmed dictionary example is kept', async () => {
  const r = await exampleQueueProbe('success');
  assert.equal(r.processed[0].kept_dictionary_example, true);
  assert.equal(r.pending.length, 1);
  assert.equal(r.errors.length, 0);
  assert.deepEqual(r.item.missing, []);
});
for (const mode of ['refused', 'empty']) test('example generation remains possible: ' + mode, async () => {
  const r = await exampleQueueProbe(mode);
  assert.equal(r.processed.length, 0);
  assert.equal(r.errors.length, 0);
  assert.ok(r.pending.includes(r.item));
  assert.equal(r.writes, mode === 'refused' ? 1 : 0);
});

// C-1212-05: only the retained dictionary language has a visible value.
for (const linked of [true, false]) for (const retained of ['en', 'uk']) {
  test('expression partner ' + retained + (linked ? ' linked' : ' before card link'), async () => {
    const field = retained === 'en' ? 'translation_ua' : 'translation_en';
    const value = retained === 'en' ? 'stray from the true faith' : 'відступити від істинної віри';
    const configure = (sb: any) => {
      const rpc = sb.rpc;
      const from = sb.from;
      sb.rpc = async (name: string, args: any) => args.p_kind === 'card_translation_basis'
        ? { data: { rows: [{ language_code: retained, value, source: 'lexin', entry_id: '42', sense_ref: 'partner' }], fp: 'only' }, error: null }
        : rpc(name, args);
      if (!linked) sb.from = (table: string) => {
        const b = from(table);
        if (table === 'expression_catalog') b.maybeSingle = async () => ({ data: { lexeme_id: null }, error: null });
        if (table === 'entity_translations') b.then = (resolve: any) => resolve({ data: [
          { ...row(retained, 'raw'), canonical_translation: value, source: 'lexin', source_entry_id: '42', enrichment_evidence: { sense_ref: 'partner' } },
          { ...row(retained, 'unconfirmed'), enrichment_evidence: { g7_unconfirmed: true } },
        ], error: null });
        return b;
      };
    };
    const r = await g7Call(store(), ok, false, [field], 'expression', false, false, false, configure);
    const ctx = JSON.parse(r.c.selectedContext);
    assert.equal(ctx[retained === 'en' ? 'kept_english_translation' : 'kept_ukrainian_translation'], value);
    assert.equal(ctx.retained_language_basis.sense_ref, 'partner');
    assert.equal(ctx.retained_language_basis.source, 'lexin');
    assert.equal(ctx.retained_language_basis.entry_id, '42');
    {
      assert.equal(r.published.length, 1, text(r.errors));
      assert.deepEqual(r.published[0].p_translations.map((t: any) => t.language_code), [retained === 'en' ? 'uk' : 'en']);
    }
  });
}

test('English alone remains insufficient for anchoring a Ukrainian example', async () => {
  const { pickCardTranslation, cardTranslationFromBasis } = await import('../ai-enrichment-worker/card-translation-anchor.ts');
  assert.equal(pickCardTranslation([row('en', 'benefit from')]), null);
  assert.equal(cardTranslationFromBasis([{ language_code: 'en', value: 'benefit from' }]), null);
});

test('G7 does not invent an English partner when the card has no translation', async () => {
  const r = await g7Call(store(), ok, false, ['translation_ua'], 'expression', false, false, false, sb => {
    const rpc = sb.rpc;
    sb.rpc = (name: string, args: any) => args.p_kind === 'card_translation_basis'
      ? { data: { rows: [], fp: 'none' }, error: null } : rpc(name, args);
  });
  assert.equal(r.c.reviewDeferred, true);
  assert.equal(r.published.length, 0);
  assert.equal(r.calls, 0);
});

test('retained EN has its own address even when a UK row is present', async () => {
  const r = await g7Call(store(), ok, false, ['translation_ua'], 'expression', false, false, false, sb => {
    const rpc = sb.rpc;
    sb.rpc = (name: string, args: any) => args.p_kind === 'card_translation_basis'
      ? { data: { rows: [
        { language_code: 'uk', value: 'старий', sense_ref: 'old-uk' },
        { language_code: 'en', value: 'stray from the true faith', sense_ref: 'current-en', source: 'lexin', entry_id: '77' },
      ], fp: 'both' }, error: null } : rpc(name, args);
  });
  assert.equal(JSON.parse(r.c.selectedContext).retained_language_basis.sense_ref, 'current-en');
});

// M301: instrument the actual G7 review path, never a real write.
for (const kind of ['expression','lexeme']) for (const lang of ['uk','en']) {
  test('M301: review the existing second sense in '+kind+' '+lang, async () => {
    const field = lang === 'uk' ? 'translation_ua' : 'translation_en';
    const senses = ['B','A'].map(id => kind === 'expression' ? {ref:id,definition:id==='B'?TEXT:'old',address:{provider:'NAOB',slug:'fare_2',anchor_id:id==='B'?'58063553':'999'}} : {sense_id:id,definition:TEXT});
    const value = lang === 'uk' ? 'відступити від істинної віри' : 'stray from the true faith';
    const configure = (sb:any) => {
      const rpc = sb.rpc;
      sb.rpc = async (name:string, args:any) => {
        const r = await rpc(name,args);
        if (args.p_kind === 'card_translation_basis') for (const t of r.data.rows) t.entry_id = '42';
        if (args.p_kind === 'card_ai_content') {
          r.data.rows[0].translations = ['A','B'].map((ref,i) => ({
            ...row(lang,i ? value : 'old primary'), id:'rank'+i, translation_rank:i+1,
            translation_type:kind==='expression'?'expression_primary':'primary',
            enrichment_evidence:{...oldEvidence,sense_ref:ref,review:{...oldEvidence.review,status:'accepted'}}
          }));
        }
        return r;
      };
    };
    const r=await g7Call(store(),ok,false,[field],kind,false,false,false,configure,senses);
    assert.equal(r.published.length,1,JSON.stringify([r.c.g7Outcome,r.errors,r.calls]));
    const payload=r.published[0];
    const rows=payload.p_translations ?? payload.p_actions.translations.rows;
    assert.deepEqual(rows.map((t:any)=>[t.language_code,t.translation,t.translation_rank,t.enrichment_evidence.sense_ref]),[[lang,value,1,'B']]);
    assert.equal(r.calls,1);
    const failed=await g7Call(store(),failure('23505 entity_translations_unique_with_entry'),false,[field],kind,false,false,false,configure,senses);
    assert.equal(failed.published.length,1);
    assert.equal(failed.calls,1);
    assert.match(JSON.stringify(failed.errors),/G7_KEEP_WRITE_FAILED/);
    assert.equal(failed.c.reviewDeferred,true);
    assert.equal(failed.processed.length,0);
    const refused=await g7Call(store(),ok,false,[field],kind,true,false,false,configure,senses);
    assert.equal(refused.published.length,0);
    assert.equal(refused.c.reviewDeferred,true);
    assert.equal(refused.c.g7Old,undefined);
    assert.match(JSON.stringify(refused.errors),/G7_SECOND_PROMOTION_REFUSED/);
    const joint=await g7Call(store(),ok,false,[field,'example'],kind,false,false,false,configure,senses);
    assert.equal(joint.published.length,1);
    const j=joint.published[0];
    const x=j.p_example ?? j.p_actions.example.row;
    const tr=(j.p_translations ?? j.p_actions.translations.rows)[0];
    assert.equal(tr.enrichment_evidence.main_sense.g7,'review:second_as_main');
    assert.deepEqual(x.enrichment_evidence.review,tr.enrichment_evidence.review);
    assert.equal(x.translation_uk,EX_UK);
  });
}

const { singleReviewCandidate } = await import('../ai-enrichment-worker/main-sense-plan.ts');
const pair = () => ['A','B'].map((ref,i) => ({translation:ref,translation_rank:i+1,
  enrichment_evidence:{sense_ref:ref,review:{status:'accepted'}}}));
const basis = () => ({basis:'expression',retained_language_basis:{source:'lexin',entry_id:'42'},senses:[{ref:'B'},{ref:'A'}]});
for (const [name,mutate] of Object.entries({
  'manual partner': (_:any,c:any)=>c.retained_language_basis.source='manual_verified',
  'missing entry': (_:any,c:any)=>delete c.retained_language_basis.entry_id,
  'different partner ref': (_:any,c:any)=>c.retained_language_basis.sense_ref='C',
  'same main': (_:any,c:any)=>c.senses.reverse(),
  'unknown old address': (r:any)=>delete r[1].enrichment_evidence.sense_ref,
  'old first without address': (r:any)=>delete r[0].enrichment_evidence.sense_ref,
  'unconfirmed': (r:any)=>r[1].enrichment_evidence.g7_unconfirmed=true,
  'not accepted': (r:any)=>r[1].enrichment_evidence.review.status='rejected',
  'same text': (r:any)=>r[1].translation='A',
  'same ref': (r:any)=>r[1].enrichment_evidence.sense_ref='A',
  'duplicate rank': (r:any)=>r[1].translation_rank=1,
  'only one row': (r:any)=>r.pop(),
  'third row': (r:any)=>r.push(r[1]),
  'source lost A': (_:any,c:any)=>c.senses.pop(),
  'duplicate ref in basis': (_:any,c:any)=>c.senses.push({ref:'B'}),
  'retained language still on A': (_:any,c:any)=>c.retained_language_basis.sense_ref='A',
})) test('M301 does not switch: '+name,()=>{
  const rows=pair(), context=basis();
  mutate(rows,context);
  assert.equal(singleReviewCandidate(rows,context),rows[0]);
});
