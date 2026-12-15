// C-1207-19 stage A (worker side): the expression basis is read through d10_basis_read_v1 and every read lands in the
// manifest; every expression publication goes through d10_publish_expression_guarded_v1 with the manifest and the
// continuation; a refused publication is a deferral (retried), never a refusal. The SQL side: c1207-19-guard-pg.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-19-guarded-publication.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';

(globalThis as any).fetch = () => Promise.reject(new Error('network call is forbidden in this test'));
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'test-key', GEMINI_API_KEY: 'test-key' } as Record<string, string>)[k];
const W = await import('../ai-enrichment-worker/index.ts');
const { basisReader, guardFailureOf } = await import('../ai-enrichment-worker/basis-manifest.ts');
const { guardDeferredError, afterGuardFailure } = await import('../ai-enrichment-worker/review-continuation-flow.ts');
const { reviewDeferral } = await import('../ai-enrichment-worker/review-risk.ts');
const { isResidueRetryable, continuationWaitOf } = await import('../_shared/d10-enrichment-residue-policy.ts');

test('basisReader: rows and fingerprint of one query; the read is recorded; a failure keeps the caller\'s code', async () => {
  const manifest: any[] = [];
  const read = basisReader(async (name, args) => {
    assert.equal(name, 'd10_basis_read_v1');
    return args.p_kind === 'bad' ? { data: null, error: { message: 'boom' } } : { data: { rows: [{ a: 1 }], fp: 'f1' }, error: null };
  }, manifest);
  assert.deepEqual(await read('expression_row', { id: 'e1' }, 'X_FAILED'), [{ a: 1 }]);
  assert.deepEqual(manifest, [{ kind: 'expression_row', args: { id: 'e1' }, fp: 'f1' }]);
  await assert.rejects(read('bad', {}, 'X_FAILED'), /^Error: X_FAILED: boom/);
  const odd = basisReader(async () => ({ data: { rows: 'no' }, error: null }), []);
  await assert.rejects(odd('k', {}, 'Y'), /Y: AI_BASIS_READ_INVALID/);
});

test('the loader reads the basis only through the manifest reads (no direct table reads) and records each', async () => {
  const kinds: string[] = [];
  const from = (table: string) => { throw new Error(`direct read of ${table}`); };
  const rpc = async (name: string, a: any) => {
    assert.equal(name, 'd10_basis_read_v1');
    kinds.push(a.p_kind);
    const rows: Record<string, unknown[]> = {
      expression_row: [{ id: 'e1', lemma: 'fare feil', raw_sources: { source: 'NAOB', glosses: [{ slug: 'fare_1', naob_form: 'fare feil',
        type: 'direct', gloss: 'komme på avveie' }] }, verification_evidence: {} }],
      latest_check: [], naob_glosses: [{ naob_slug: 'fare_1', anchor_id: 'a1', expression_lemma: 'fare feil', gloss_text: 'komme på avveie',
        gloss_type: 'direct' }], synonym_hints: [], card_content: [{ translations: [], examples: [] }] };
    return { data: { rows: rows[a.p_kind] ?? [], fp: `fp-${a.p_kind}` }, error: null };
  };
  const c: any = { kind: 'expression', id: 'e1', lemma: 'fare feil', pos: 'expression' };
  await W.loadExpressionContext({ from, rpc } as any, c);
  assert.ok(c.selectedContext, 'the context is built');
  assert.deepEqual(c.basisManifest.map((x: any) => x.kind), kinds);
  for (const k of ['expression_row', 'latest_check', 'synonym_hints', 'card_content']) assert.ok(kinds.includes(k), k);
  assert.ok(c.basisManifest.every((x: any) => x.fp === `fp-${x.kind}`));
});

test('a history over 200 items and a missing row keep their codes', async () => {
  const rpc = (over: Record<string, unknown[]>) => async (_n: string, a: any) =>
    ({ data: { rows: over[a.p_kind] ?? [], fp: 'f' }, error: null });
  const c: any = { kind: 'expression', id: 'e1', lemma: 'fare feil', pos: 'expression' };
  await assert.rejects(W.loadExpressionContext({ rpc: rpc({}) } as any, c), /AI_EXPRESSION_CONTEXT_READ_FAILED: no row/);
  await assert.rejects(W.loadExpressionContext({ rpc: rpc({ expression_row: [{ id: 'e1', lemma: 'fare feil' }],
    latest_check: [{ history_limit: true }] }) } as any, c), /AI_EXPRESSION_SOURCE_HISTORY_LIMIT/);
  await assert.rejects(W.loadExpressionContext({ rpc: rpc({ expression_row: [{ id: 'e1', lemma: 'fare feil 2' }] }) } as any, c),
    /AI_EXPRESSION_IDENTITY_MISMATCH/);
});

test('every expression publication goes through the guarded wrapper with the manifest and the continuation', async () => {
  const sent: any[] = [];
  const client: any = { rpc: async (name: string, args: any) => { sent.push({ name, args }); return { data: { ok: true }, error: null }; } };
  const manifest = [{ kind: 'expression_row', args: { id: 'e1' }, fp: 'f' }];
  const c: any = { kind: 'expression', id: 'e1', basisManifest: manifest,
    publishContinuation: { id: 'r1', token: 't', context_sha: 's', note: 'written' } };
  await W.publishExpressionGuarded(client, c, 'v4', [{ t: 1 }], null);
  assert.equal(sent[0].name, 'd10_publish_expression_guarded_v1');
  assert.deepEqual(sent[0].args, { p_expression_id: 'e1', p_variant: 'v4', p_translations: [{ t: 1 }], p_example: null,
    p_manifest: manifest, p_continuation: { id: 'r1', token: 't', context_sha: 's', note: 'written' } });
  const none = await W.publishExpressionGuarded(client, { kind: 'expression', id: 'e2' } as any, 'example_v1', null, { x: 1 });
  assert.match(none.error.message, /AI_BASIS_MANIFEST_REQUIRED/);
  assert.equal(sent.length, 1, 'nothing is sent without a manifest');
});

test('a refused publication is a deferral: the right cause, retried; the continuation superseded / given back / untouched', async () => {
  assert.equal(guardFailureOf(new Error('EXPRESSION_ATOMIC_PUBLISH_FAILED: AI_BASIS_CHANGED: naob_glosses changed')), 'basis_changed');
  assert.equal(guardFailureOf('x AI_CONTINUATION_NOT_OWNER y'), 'not_owner');
  assert.equal(guardFailureOf('AI_BASIS_BUSY: a writer'), 'basis_busy');
  assert.equal(guardFailureOf('EXPRESSION_TRANSLATION_REVIEW_REQUIRED'), null);
  const card = { kind: 'expression', id: 'e1', lemma: 'fare feil' };
  for (const [g, cause] of [['basis_changed', 'error'] /* C-1215-03: paid for, an attempt */, ['basis_busy', 'budget'], ['not_owner', 'claimed']] as const) {
    const e = guardDeferredError(card, g);
    assert.equal(reviewDeferral(String(e.error)), cause, g);
    assert.equal(continuationWaitOf([String(e.error)]) !== null, g !== 'basis_changed', `${g}: a free wait only while the verdict is kept`);
    assert.equal(isResidueRetryable(200, { error: e.error }), true, g);
  }
  assert.equal(isResidueRetryable(200, { error: 'EXPRESSION_ATOMIC_PUBLISH_FAILED: AI_BASIS_CHANGED: x' }), true);
  assert.equal(isResidueRetryable(200, { error: 'G7_KEEP_WRITE_FAILED: AI_BASIS_BUSY' }), true);
  const log: string[] = [];
  const store: any = { close: async (_i: string, _t: string, s: string) => { log.push(`close:${s}`); return true; },
    release: async () => { log.push('release'); return 0; } };
  const k: any = { row: { id: 'r1' }, ident: { contextSha: 's' } };
  await afterGuardFailure(store, 't', k, 'basis_changed');
  await afterGuardFailure(store, 't', k, 'basis_busy');
  await afterGuardFailure(store, 't', k, 'not_owner');
  await afterGuardFailure(store, 't', undefined, 'basis_changed');
  assert.deepEqual(log, ['close:superseded', 'release']);
});
