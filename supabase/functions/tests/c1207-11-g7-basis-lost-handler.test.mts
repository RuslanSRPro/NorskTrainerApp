// C-1207-11: handler-level proof for G7 (reviewExistingTranslations): an old AI translation confirmed with a meaning basis
// whose today's context has none -> AI_BASIS_LOST: NO model call, NO generation, NO write / removal, the card leaves the call.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-11-g7-basis-lost-handler.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { reviewExistingTranslations } from '../ai-enrichment-worker/index.ts';
import { isResidueRetryable } from '../_shared/d10-enrichment-residue-policy.ts';
import { basisReadFromTables } from './helpers/basis-read-from-tables.mts';   // C-1207-19 stage B

const naobSource = { provider: 'NAOB', slug: 'fare_1', anchor_id: '58063553', context: null };   // C-1207-12: identity
const oldEvidence = { review: { approved_proposal: { context: { basis: 'expression',
  definitions: ['komme på avveie (i religiøs henseende)'], sources: [naobSource] }, answer: {} } } };
const row = (lang: string, translation: string) => ({ id: `r-${lang}`, language_code: lang, translation, source: 'ai_fallback',
  translation_type: 'expression_primary', translation_rank: 1, enrichment_evidence: oldEvidence });

function fakeSupabase(calls: string[]) {
  const q: any = (table: string) => {
    const b: any = { select: () => b, eq: () => b, in: () => b, limit: () => b, order: () => b,
      then: (res: any) => { calls.push(`read:${table}`); res({ data: table === 'entity_translations' ? [row('uk', 'помилятися'), row('en', 'to make a mistake')] : [], error: null }); } };
    for (const m of ['insert', 'update', 'upsert', 'delete']) b[m] = () => { calls.push(`WRITE:${table}.${m}`); return b; };
    return b;
  };
  // C-1207-13: the NAOB identity of today's publication of fare_2 (the node is native and belongs to the verb article)
  return { from: q, rpc: (name: string, args: any) => { calls.push(`RPC:${name}`); if (name === 'd10_basis_read_v1') return basisReadFromTables(q, args); return Promise.resolve({ data: name === 'd10_naob_basis_identity_v1'
    ? { 'cur|fare_2': { identity: { headword: 'fare', pos_bases: ['verb'], anchors: ['58063553'] }, native_anchors: ['58063553'], sha: 'y' } }
    : null, error: null }); } } as any;
}

function candidate(context: unknown) {
  return { kind: 'expression', id: 'e1', lemma: 'fare feil', pos: 'expression', revalidateAi: true, diagnoseOnly: false,
    selectedContext: JSON.stringify(context) } as any;
}

async function run(context: unknown) {
  const calls: string[] = [], fetches: string[] = [];
  const realFetch = globalThis.fetch;
  (globalThis as any).fetch = async (u: any) => { fetches.push(String(u)); throw new Error('network call is forbidden in this test'); };
  const storeCalls: string[] = [];
  const store: any = new Proxy({}, { get: (_t, k) => async () => { storeCalls.push(String(k)); return null; } });
  const c = candidate(context);
  const pending = [{ candidate: c, missing: ['translation_ua', 'translation_en'], needsReview: [], existingEnglishTranslation: null }];
  const processed: any[] = [], errors: any[] = [];
  try {
    await reviewExistingTranslations(fakeSupabase(calls), pending as any, processed, errors,
      { store, claimToken: 't', deadlineAt: Date.now() + 60000, dryRun: false });
  } finally { (globalThis as any).fetch = realFetch; }
  return { calls, fetches, storeCalls, c, processed, errors };
}

test('basis lost: no model call, no write, no removal, card leaves the call with AI_BASIS_LOST', async () => {
  const r = await run({ basis: 'none', definitions: [], senses: [], hint_definitions: ['a foreign hint'] });
  assert.deepEqual(r.fetches, [], 'no model/HTTP call');
  // C-1207-19 stage B: reading the old content through d10_basis_read_v1 is a read, not a side effect
  assert.deepEqual(r.calls.filter((x) => x.startsWith('WRITE') || (x.startsWith('RPC') && x !== 'RPC:d10_basis_read_v1')), [], 'no write, no rpc');
  assert.equal(r.processed.length, 0, 'nothing kept or counted as fresh confirmation');
  assert.equal(r.c.reviewDeferred, true, 'the card leaves the call: no regeneration');
  assert.equal(r.errors.length, 1);
  assert.match(String(r.errors[0].error), /^AI_BASIS_LOST/);
  assert.equal(r.storeCalls.length, 0, 'no continuation is created or kept');
});

test('AI_BASIS_LOST goes straight to problems: not retried as a transient failure', () => {
  assert.equal(isResidueRetryable(200, { errors: [{ error: 'AI_BASIS_LOST: the old AI translation was confirmed against a ' +
    'meaning basis that today\'s context does not have; nothing is reviewed, regenerated or retired, the existing content is kept' }] }), false);
});

test('control: with a basis in today\'s context the guard does not fire (the review is attempted)', async () => {
  const r = await run({ basis: 'expression', definitions: ['komme på avveie (i religiøs henseende)'], senses: [], sources: [{ ...naobSource, slug: 'fare_2' }] });
  assert.ok(!r.errors.some((e) => /AI_BASIS_LOST/.test(String(e.error))));
});
