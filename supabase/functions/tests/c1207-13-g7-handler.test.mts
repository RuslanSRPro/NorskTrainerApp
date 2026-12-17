// C-1207-13: G7 (reviewExistingTranslations) with the NAOB identities read from the database:
//  a failed read is a deferral (retried), never AI_BASIS_LOST (D73); a proven continuity admits the old translation to the
//  review and is kept on the card; a contradiction is AI_BASIS_LOST: no model call, no write, the card leaves the call.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-13-g7-handler.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisReadFromTables } from './helpers/basis-read-from-tables.mts';   // C-1207-19 stage B

let current: ((u: any, init: any) => Promise<Response>) | null = null;
(globalThis as any).fetch = (u: any, init: any) => current ? current(u, init) : Promise.reject(new Error('network call is forbidden in this test'));
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'test-key', GEMINI_API_KEY: 'test-key' } as Record<string, string>)[k];
const W = await import('../ai-enrichment-worker/index.ts');
const { isResidueRetryable } = await import('../_shared/d10-enrichment-residue-policy.ts');

const TEXT = 'komme på avveie (i religiøs henseende); avvike fra den rette tro; jf. fare vill';
const oldContext = { basis: 'expression', definitions: [TEXT], sources: [{ provider: 'NAOB', slug: 'fare_1', anchor_id: '58063553', via: 'reference' }] };
const oldEvidence = { review: { reviewed_at: '2026-12-07T20:12:00.000Z', approved_proposal: { context: oldContext, answer: {} } } };
const today = JSON.stringify({ basis: 'expression', expression_id: 'e1', lemma: 'fare feil', pos: 'expression', definitions: [TEXT],
  examples: [], sources: [{ provider: 'NAOB', slug: 'fare_2', anchor_id: '58063553', via: 'reference' }], translation_constraints: [] });
const row = (lang: string, t: string) => ({ id: `r-${lang}`, language_code: lang, translation: t, source: 'ai_fallback',
  translation_type: 'expression_primary', translation_rank: 1, enrichment_evidence: oldEvidence, updated_at: '2026-12-07T20:12:05Z' });
const verb = { headword: 'fare', pos_bases: ['verb'], anchors: ['58063553'], definitions: [] };

function db(rpc: (name: string, args: any) => { data: unknown; error: unknown }) {
  const calls: string[] = [];
  const q: any = (table: string) => {
    const b: any = { select: () => b, eq: () => b, in: () => b, limit: () => b, order: () => b,
      then: (res: any) => res({ data: table === 'entity_translations' ? [row('uk', 'відступити від істинної віри'), row('en', 'stray from the true faith')] : [], error: null }) };
    for (const m of ['insert', 'update', 'upsert', 'delete']) b[m] = () => { calls.push(`WRITE:${table}`); return b; };
    return b;
  };
  return { calls, client: { from: q, rpc: (name: string, args: any) => { calls.push(`RPC:${name}`);
    if (name === 'd10_basis_read_v1') return basisReadFromTables(q, args);   // the read of the old content (C-1207-19 stage B)
    return Promise.resolve(rpc(name, args)); } } as any };
}
async function run(rpc: (name: string, args: any) => { data: unknown; error: unknown }) {
  const d = db(rpc);
  const model: string[] = [];
  current = async (u) => { model.push(String(u)); return new Response('stop', { status: 500 }); };
  const c: any = { kind: 'expression', id: 'e1', lemma: 'fare feil', pos: 'expression', revalidateAi: true, diagnoseOnly: false, selectedContext: today };
  const errors: any[] = [];
  try {
    await leased(W.reviewExistingTranslations)(d.client, [{ candidate: c, missing: ['translation_ua', 'translation_en'], needsReview: [], existingEnglishTranslation: null }] as any,
      [], errors, { store: {} as any, claimToken: 't', deadlineAt: Date.now() + 60000, dryRun: true });
  } finally { current = null; }
  return { c, errors, model, calls: d.calls };
}

test('the identity read fails -> deferral (retried), not AI_BASIS_LOST, no model call', async () => {
  const r = await run(() => ({ data: null, error: { message: 'connection reset' } }));
  assert.equal(r.model.length, 0);
  assert.equal(r.c.reviewDeferred, true);
  assert.match(String(r.errors[0]?.error), /^AI_BASIS_IDENTITY_READ_FAILED/);
  assert.ok(!r.errors.some((e) => /AI_BASIS_LOST/.test(String(e.error))));
  assert.equal(isResidueRetryable(200, { errors: r.errors }), true);
});

test('fare feil renumbered (1065 A facts): identity proven -> the old translation is reviewed, the continuity kept on the card', async () => {
  let asked: any = null;
  const r = await run((name, args) => { asked = args; return { data: name === 'd10_naob_basis_identity_v1' ? {
    'old|fare_1|2026-12-07T20:12:00.000Z': { identity: verb, sha: '93d6c289def5' },
    'cur|fare_2': { identity: verb, sha: 'd6ec2a745ac0', native_anchors: ['58063553'] } } : null, error: null }; });
  assert.deepEqual(asked.p_items.map((x: any) => x.k).sort(), ['cur|fare_2', 'old|fare_1|2026-12-07T20:12:00.000Z']);
  assert.ok(!r.errors.some((e) => /AI_BASIS/.test(String(e.error))), JSON.stringify(r.errors).slice(0, 300));
  assert.equal(r.c.basisContinuity?.mode, 'identity');
  assert.ok(r.model.length > 0, 'the review was asked');
});

test('the node under another article today -> AI_BASIS_LOST article_conflict: no model call, no write, card leaves the call', async () => {
  const r = await run(() => ({ data: {
    'old|fare_1|2026-12-07T20:12:00.000Z': { identity: verb, sha: '93d6' },
    'cur|fare_2': { identity: { ...verb, pos_bases: ['noun'] }, sha: 'z', native_anchors: ['58063553'] } }, error: null }));
  assert.equal(r.model.length, 0);
  assert.deepEqual(r.calls.filter((x) => x.startsWith('WRITE')), []);
  assert.equal(r.c.reviewDeferred, true);
  assert.match(String(r.errors[0]?.error), /^AI_BASIS_LOST: article_conflict/);
  assert.equal(isResidueRetryable(200, { errors: r.errors }), false, 'straight to problems');
});
