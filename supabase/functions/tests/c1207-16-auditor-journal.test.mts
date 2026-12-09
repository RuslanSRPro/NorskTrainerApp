// C-1207-16 (decided 09.12.2026): job-completion-auditor never generates AI content outside the journal of the AI chains.
// Handler-level: the auditor's own request handler runs against a fake database and a fake ai-enrichment-worker.
//  - a final refusal of the chain (no_data) -> the audit: ZERO generating calls (dry_run false), no write of content,
//    the item counts as decided, the reason of the chain stays in the report;
//  - no final outcome (never run) -> no call either, counted as ai_chain_required_items (the supervisor reroutes it);
//  - a technical failure (failed) -> listed, never healed; a failed journal read -> the audit fails (retried), no call;
//  - the publication of the expression cards still runs.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-16-auditor-journal.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { aiChainRoute } from '../job-completion-auditor/ai-chain-route.ts';

const JOB = '4bde3706-1670-40fe-a755-4c2d7d5d1237', ITEM = '11111111-1111-4111-8111-111111111111', EXPR = 'a7a3374e-ad75-4385-bbeb-03b445dc8c4e';
const env: Record<string, string> = { SUPABASE_URL: 'https://fake.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'service' };
(globalThis as any).Deno.env.get = (k: string) => env[k];

let db: { states: unknown; statesError?: unknown; calls: string[] } = { states: [], calls: [] };
const result = (data: unknown, extra: Record<string, unknown> = {}) => Promise.resolve({ data, error: null, ...extra });
(globalThis as any).__fakeSupabase = {
  from: (table: string) => {
    const q: any = { _head: false };
    for (const m of ['select', 'eq', 'or', 'order', 'in', 'is', 'limit']) q[m] = (...a: any[]) => {
      if (m === 'select' && a[1]?.head) q._head = true; return q; };
    q.range = () => { db.calls.push(`read:${table}`); return result([{ id: ITEM, lexeme_id: null, expression_id: EXPR,
      normalized_lemma: 'som et tent lys', surface_form: 'som et tent lys', match_type: 'expression', lexemes: null }], { count: 1 }); };
    q.then = (res: any) => res({ data: [], error: null, count: 0 });   // the head count of unpromoted items
    for (const m of ['insert', 'update', 'upsert', 'delete']) q[m] = () => { db.calls.push(`WRITE:${table}`); return q; };
    return q;
  },
  rpc: (name: string, _args: any) => {
    db.calls.push(`rpc:${name}`);
    if (name === 'd10_job_gray_family_audit_v1') return result({ ok: true, gray_ids: [], blocked_count: 0, gray_count: 0 });
    if (name === 'd10_publish_job_expression_cards_v1') return result({ ok: true, cards: [{ expression_id: EXPR, lexeme_id: 'l1' }], unpublished_expression_ids: [] });
    if (name === 'd10_job_ai_chain_states_v1') return db.statesError ? Promise.resolve({ data: null, error: db.statesError }) : result(db.states);
    return result(null);
  },
};
const aiCalls: any[] = [];
(globalThis as any).fetch = async (u: any, init: any) => {
  const body = JSON.parse(String(init?.body ?? '{}'));
  aiCalls.push({ url: String(u), body });
  return new Response(JSON.stringify(body.dry_run ? { ok: true, processed: [{ kind: 'expression', id: EXPR, skipped: false,
    missing: ['translation_ua', 'translation_en', 'example'] }] } : { ok: true, processed: [{ kind: 'expression', id: EXPR, translations_written: 2 }] }),
    { status: 200, headers: { 'Content-Type': 'application/json' } });
};
await import('../job-completion-auditor/index.ts');
const handler = (globalThis as any).__served as (r: Request) => Promise<Response>;

async function audit(states: unknown, statesError?: unknown) {
  db = { states, statesError, calls: [] }; aiCalls.length = 0;
  const res = await handler(new Request('https://fake/functions/v1/job-completion-auditor', { method: 'POST',
    headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ job_id: JOB, heal: true, limit: 10, offset: 0 }) }));
  return { status: res.status, body: await res.json(), generating: aiCalls.filter((c) => c.body.dry_run === false), calls: db.calls };
}
const state = (status: string, outcome: string | null, error: string | null = null) =>
  [{ item_id: ITEM, chain: 'expression_ai_fallback', status, outcome_code: outcome, error_code: error }];

test('a final refusal of the chain -> zero generating calls, no content write, decided with the chain\'s reason', async () => {
  const r = await audit(state('no_data', 'ai_review_rejected', 'AI_SENSE_REF_UNKNOWN'));
  assert.equal(r.status, 200);
  assert.equal(r.generating.length, 0, 'no ai-enrichment-worker call with dry_run false');
  assert.deepEqual(r.calls.filter((c) => c.startsWith('WRITE')), []);
  const item = r.body.audited.find((a: any) => a.id === EXPR);
  assert.equal(item.complete, true);
  assert.equal(item.heal_error, 'AI_CHAIN_DECISION: no_data ai_review_rejected AI_SENSE_REF_UNKNOWN');
  assert.equal(r.body.ai_chain_required_items, 0);
  assert.equal(r.body.items_still_incomplete_after_heal, 0);
  assert.ok(r.calls.includes('rpc:d10_publish_job_expression_cards_v1'), 'the publication of the cards still runs');
});

test('no final outcome (chain never ran) -> no generating call; counted for the reroute through the chains', async () => {
  const r = await audit([]);
  assert.equal(r.generating.length, 0);
  const item = r.body.audited.find((a: any) => a.id === EXPR);
  assert.equal(item.complete, false);
  assert.equal(item.heal_error, 'AI_CHAIN_NOT_RUN');
  assert.equal(r.body.ai_chain_required_items, 1);
});

test('a technical failure of the chain -> listed, never healed', async () => {
  const r = await audit(state('failed', 'retry_exhausted'));
  assert.equal(r.generating.length, 0);
  const item = r.body.audited.find((a: any) => a.id === EXPR);
  assert.deepEqual([item.complete, item.healed], [false, false]);
  assert.equal(r.body.ai_chain_required_items, 0);
  assert.equal(r.body.items_still_incomplete_after_heal, 1);
});

test('a failed read of the journal decides nothing: the audit fails (retried), no call', async () => {
  const r = await audit(null, { message: 'connection reset' });
  assert.equal(r.status, 500);
  assert.match(String(r.body.error), /AI_CHAIN_STATES_READ_FAILED/);
  assert.equal(r.generating.length, 0);
});

test('routing rules', () => {
  assert.equal(aiChainRoute('expression', ['translation_ua'], state('done', 'ai_kept') as any).route, 'decision');
  assert.equal(aiChainRoute('expression', ['notes'], state('done', 'ai_kept') as any).complete, false);
  assert.equal(aiChainRoute('expression', ['example'], state('retry', null) as any).reason, 'AI_CHAIN_PENDING: retry');
  assert.equal(aiChainRoute('lexeme', ['translation_ua'], state('no_data', 'x') as any).route, 'required', 'a word reads its own chain');
});
