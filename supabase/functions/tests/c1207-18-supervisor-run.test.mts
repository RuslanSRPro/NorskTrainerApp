// C-1207-18: the supervisor run as a handler (processJobForTick) on an in-memory model of the lock functions of
// 20261209130000 (claim hands out a token; renew / save state / release only with the current token; a stale lock is
// claimed again after 120 s). Covers: the open continuation gets the long step (60 s window, only when the tick has
// >= 90 s left; otherwise the next tick starts at once), the rest of the page goes on in an ordinary step, and two runs of
// ONE job in ONE process (a late handler and a newer run) - the late one changes neither the state nor the newer lock.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-18-supervisor-run.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';

const JOB = '11111111-1111-1111-1111-111111111111';
const EXPR = '22222222-2222-2222-2222-222222222222';
type Row = { job_id: string; stage: string; enrichment_chain_index: number; enrichment_offsets: Record<string, number>;
  audit_offset: number; last_error: string | null; locked_at: number | null; lock_token: string | null };
const db = {
  now: 0, row: null as Row | null, open: [] as string[], saves: [] as Array<{ token: string; ok: boolean; offsets: any }>,
  releases: [] as Array<{ token: string; ok: boolean }>, renews: [] as Array<{ token: string; ok: boolean }>,
};
let tokenNo = 0;
const ok = (data: unknown) => Promise.resolve({ data, error: null });
const rpc = (name: string, a: any) => {
  const r = db.row!;
  switch (name) {
    case 'd10_supervisor_claim_v2': {
      const stale = Math.max(a.p_stale_seconds ?? 120, 120) * 1000;
      if ((r.locked_at === null || r.locked_at < db.now - stale) && !['done', 'needs_manual_review'].includes(r.stage)) {
        r.locked_at = db.now; r.lock_token = `t${++tokenNo}`; return ok(r.lock_token);
      }
      return ok(null);
    }
    case 'd10_supervisor_renew_v2': { const y = r.lock_token === a.p_token; if (y) r.locked_at = db.now; db.renews.push({ token: a.p_token, ok: y }); return ok(y); }
    case 'd10_supervisor_release_v2': { const y = r.lock_token === a.p_token; if (y) { r.locked_at = null; r.lock_token = null; }
      db.releases.push({ token: a.p_token, ok: y }); return ok(y); }
    case 'd10_supervisor_save_state_v2': {
      const y = r.lock_token === a.p_token;
      if (y) Object.assign(r, { stage: a.p_row.stage, enrichment_chain_index: a.p_row.enrichment_chain_index,
        enrichment_offsets: structuredClone(a.p_row.enrichment_offsets), audit_offset: a.p_row.audit_offset, last_error: a.p_row.last_error });
      db.saves.push({ token: a.p_token, ok: y, offsets: a.p_row.enrichment_offsets }); return ok(y);
    }
    case 'd10_job_open_review_continuations_v1': return ok([...db.open]);
    default: return ok(null);   // step log and other writes of the tick
  }
};
const builder = (table: string): any => {
  const q: any = {};
  for (const m of ['select', 'eq', 'in', 'is', 'or', 'order', 'limit', 'range', 'not', 'gte', 'lte', 'neq', 'update', 'insert', 'upsert']) q[m] = () => q;
  q.maybeSingle = () => ok(table === 'pipeline_supervisor_state' && db.row ? structuredClone(db.row) : null);
  q.single = q.maybeSingle;
  q.then = (res: any, rej: any) => ok([]).then(res, rej);
  return q;
};
(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://fake.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 's' } as Record<string, string>)[k];
(globalThis as any).__fakeSupabase = { from: builder, rpc };

// the batch worker as seen by the supervisor; every call is recorded, the answer comes from `answer`
type Call = { body: any };
let calls: Call[] = [];
let answer: (body: any, n: number) => Promise<Record<string, unknown>> = async () => ({});
(globalThis as any).fetch = async (url: unknown, init: any) => {
  assert.match(String(url), /\/functions\/v1\/job-enrichment-batch-worker$/);
  const body = JSON.parse(init.body); calls.push({ body });
  const data = await answer(body, calls.length);
  return new Response(JSON.stringify({ ok: true, job_id: JOB, chain: body.chain, offset: body.offset, limit: body.limit, ...data }));
};
const S = await import('../pipeline-supervisor/index.ts');
const realNow = Date.now;

function reset(open: string[]) {
  tokenNo = 0; calls = []; db.open = open; db.saves = []; db.releases = []; db.renews = []; db.now = realNow();
  db.row = { job_id: JOB, stage: 'enrichment', enrichment_chain_index: 8,   // expression_ai_fallback
    enrichment_offsets: { '__d10_pre_enrichment_admission_done_v1': 1, '__d10_chain_order': 2 }, audit_offset: 0, last_error: null, locked_at: null, lock_token: null };
}
const page = (extra: Record<string, unknown>) => ({ processed: 3, successful: 0, failed: 0, retryable: 0, permanent: 0,
  has_more: false, next_offset: null, total: 3, residue_failed: 0, ...extra });

test('a due open continuation gets the long step (60 s window), the rest of the page goes on in an ordinary step at once', async () => {
  reset([EXPR]);
  answer = async (body, n) => {
    if (n === 1) { db.open = []; return page({ residue_waiting: 2, long_step: { items: 1, skipped_waiting: 2 } }); }   // long items not due again
    return page({ residue_waiting: 1 });   // the ordinary step: something still waits for its retry -> cooldown
  };
  const r = await S.processJobForTick(JOB, 'tick-1', Date.now());
  assert.equal(calls.length, 2);
  assert.equal(calls[0].body.chain, 'expression_ai_fallback');
  assert.equal(calls[0].body.continuation_window_ms, 60000, 'the long step carries the 60 s window');
  assert.equal(calls[1].body.continuation_window_ms, undefined, 'the next step is ordinary');
  assert.equal(r.more_work, false);
  assert.equal(db.row!.lock_token, null, 'released');
  assert.ok(db.saves.every(s => s.ok));
});

test('too little tick time for the long step: no call, the next tick starts at once (more_work)', async () => {
  reset([EXPR]);
  answer = async () => { throw new Error('no worker call expected'); };
  const r = await S.processJobForTick(JOB, 'tick-2', Date.now() - 31000);   // 120 - 31 = 89 s left < 80 + 10
  assert.equal(calls.length, 0);
  assert.equal(r.long_step_waits, true);
  assert.equal(r.more_work, true);
  // the next tick (fresh time) runs it
  answer = async () => { db.open = []; return page({ residue_waiting: 1 }); };
  await S.processJobForTick(JOB, 'tick-3', Date.now());
  assert.equal(calls[0].body.continuation_window_ms, 60000);
});

test('no open continuation: ordinary step only, never the window', async () => {
  reset([]);
  answer = async () => page({ residue_waiting: 1 });
  await S.processJobForTick(JOB, 'tick-4', Date.now());
  assert.equal(calls.length, 1);
  assert.equal(calls[0].body.continuation_window_ms, undefined);
});

test('two runs of one job in one process: the late run writes nothing and does not release the newer lock', async () => {
  reset([]);
  let openGate!: () => void;
  const gate = new Promise<void>((res) => { openGate = res; });
  let newerInside!: () => void;
  const newerStarted = new Promise<void>((res) => { newerInside = res; });
  let releaseNewer!: () => void;
  const newerGate = new Promise<void>((res) => { releaseNewer = res; });
  answer = async (_body, n) => {
    if (n === 1) { await gate; return page({ residue_waiting: 0, has_more: true, next_offset: 15 }); }   // the OLD run, late
    newerInside(); await newerGate; return page({ residue_waiting: 1 });                                 // the NEWER run
  };
  const late = S.processJobForTick(JOB, 'tick-old', Date.now());
  while (calls.length < 1) await new Promise(r => setTimeout(r, 5));
  db.now += 121000;                                   // the old lock is stale: cron / kick claims the job again
  const newer = S.processJobForTick(JOB, 'tick-new', Date.now());
  await newerStarted;
  const newToken = db.row!.lock_token;
  assert.equal(newToken, 't2');
  openGate();                                         // the late answer arrives while the newer run holds the job
  const lateResult = await late;
  assert.equal(db.row!.lock_token, 't2', 'the late run did not release the newer lock');
  assert.equal(db.row!.enrichment_offsets.expression_ai_fallback, undefined, 'the late page result was not saved');
  assert.ok(db.saves.filter(s => s.token === 't1').every(s => !s.ok), 'every save of the late run was refused');
  assert.ok(db.releases.some(x => x.token === 't1' && !x.ok));
  assert.equal(lateResult.more_work, false, 'the late run stops');
  releaseNewer();
  await newer;
  assert.ok(db.saves.some(s => s.token === 't2' && s.ok), 'the newer run saves with its own token');
  assert.equal(db.row!.lock_token, null, 'the newer run released its own lock');
});
