// C-1207-05 (decided 07.12.2026, groups 2-3): a chain is complete only by the per-item journal.
// A model of one enrichment chain on the REAL page contract (evaluateEnrichmentPage, enrichmentPageStep, chainCoverageStep):
// the set is read by offset in id order (as the chains' page queries), the journal keeps one outcome per item, and the
// supervisor moves page by page. Three scenarios from the review of query 1030:
//   1. an item is added to the set before the current offset (it falls on a page already read);
//   2. an item leaves the set during the run (the next items move one place back, one of them over the page border);
//   3. a page answers invalid until its attempts are used up (the page is skipped).
// Old behaviour (end of the chain = no more pages) leaves an item without any outcome in every scenario;
// new behaviour (end of the pages -> journal check -> one more pass -> CHAIN_NOT_REACHED) gives every item of the set
// an outcome: a result, or a named problem.
// Run: node --experimental-strip-types --test tests/c1207-05-chain-coverage.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { chainCoverageStep, enrichmentPageStep, evaluateEnrichmentPage, MAX_COVERAGE_SWEEPS }
  from '../supabase/functions/_shared/d10-enrichment-page-contract.ts';

type Status = 'done' | 'no_data' | 'failed';
const FINAL = new Set(['done', 'no_data', 'failed']);
const LIMIT = 3;
const MAX_PAGE_ATTEMPTS = 3;
const CHAIN = 'lexeme_translation';

type World = {
  set: string[];                                   // ids of the chain's set now
  journal: Map<string, { status: Status; code: string }>;
  brokenPages: Set<number>;                        // offsets whose page answers invalid
  onPage?: (offset: number, w: World) => void;     // changes the set while the chain runs
  workerCalls: number;
  sent: Map<string, number>;                       // how often each item was sent to the source
};

function worker(w: World, offset: number) {
  w.workerCalls++;
  w.onPage?.(offset, w);
  if (w.brokenPages.has(offset)) return { data: null, networkError: 'timeout' };
  const sorted = [...w.set].sort();
  const page = sorted.slice(offset, offset + LIMIT);
  let processed = 0;
  for (const id of page) {
    if (w.journal.has(id)) continue;               // the claim skips items with a final outcome
    w.journal.set(id, { status: 'done', code: 'worker_completed' });
    w.sent.set(id, (w.sent.get(id) ?? 0) + 1);
    processed++;
  }
  const hasMore = sorted.length > offset + LIMIT;
  return { data: { chain: CHAIN, offset, processed: page.length, has_more: hasMore,
    next_offset: hasMore ? offset + LIMIT : null, residue_waiting: 0, residue_failed: 0, ok: true, failed: 0, worked: processed },
    networkError: null };
}

function uncovered(w: World) { return [...w.set].filter((id) => !FINAL.has(w.journal.get(id)?.status ?? '')); }

function runChain(w: World, mode: 'old' | 'new') {
  let offset = 0;
  let sweeps = 0;
  const pageAttempts = new Map<number, number>();
  for (let step = 0; step < 200; step++) {
    const answer = worker(w, offset);
    const verdict = evaluateEnrichmentPage(answer.data, { chain: CHAIN, offset, networkError: answer.networkError });
    const action = enrichmentPageStep(verdict, pageAttempts.get(offset) ?? 0, MAX_PAGE_ATTEMPTS);
    let atEnd = false;
    if (action === 'retry_page') { pageAttempts.set(offset, (pageAttempts.get(offset) ?? 0) + 1); continue; }
    if (action === 'wait') continue;
    if (action === 'skip_page') {
      pageAttempts.delete(offset);
      offset += LIMIT;
      atEnd = offset >= w.set.length;
    } else if (verdict.kind === 'page_done') {
      if (verdict.hasMore) offset = verdict.nextOffset!; else atEnd = true;
    }
    if (!atEnd) continue;
    if (mode === 'old') return { sweeps: 0, closed: 0 };
    const next = chainCoverageStep(uncovered(w).length, sweeps);
    if (next === 'complete') return { sweeps, closed: 0 };
    if (next === 'sweep') { sweeps++; offset = 0; pageAttempts.clear(); continue; }
    const left = uncovered(w);                     // d10_close_uncovered_chain_items_v1
    for (const id of left) w.journal.set(id, { status: 'failed', code: 'chain_not_reached' });
    return { sweeps, closed: left.length };
  }
  throw new Error('chain did not end');
}

const ids = (n: number) => Array.from({ length: n }, (_, i) => `i${String(i + 10).padStart(3, '0')}`);
const world = (set: string[], extra: Partial<World> = {}): World =>
  ({ set: [...set], journal: new Map(), brokenPages: new Set(), workerCalls: 0, sent: new Map(), ...extra });

// scenario 1: while page 6 is read, an item with a small id joins the set (an admitted family item, a late promotion)
const addBeforeOffset = (offset: number, w: World) => { if (offset === 6 && !w.set.includes('i000')) w.set.push('i000'); };
// scenario 2: while page 3 is read, the first item leaves the set (its stage changed): every item moves one place back
const leaveSet = (offset: number, w: World) => { if (offset === 3 && w.set.includes('i010')) w.set = w.set.filter((x) => x !== 'i010'); };

test('chainCoverageStep: complete only at zero, one sweep, then close', () => {
  assert.equal(MAX_COVERAGE_SWEEPS, 1);
  assert.equal(chainCoverageStep(0, 0), 'complete');
  assert.equal(chainCoverageStep(0, 1), 'complete');
  assert.equal(chainCoverageStep(2, 0), 'sweep');
  assert.equal(chainCoverageStep(2, 1), 'close_uncovered');
  for (const bad of [-1, 1.5, Number.NaN, Number.POSITIVE_INFINITY]) {
    assert.throws(() => chainCoverageStep(bad, 0), /COVERAGE_COUNT_INVALID/);
  }
});

test('scenario 1, item added before the offset: old leaves it without outcome, new processes it in the sweep', () => {
  const old = world(ids(9), { onPage: addBeforeOffset });
  runChain(old, 'old');
  assert.ok(uncovered(old).length > 0, 'old behaviour: an item of the set has no outcome');

  const neu = world(ids(9), { onPage: addBeforeOffset });
  const r = runChain(neu, 'new');
  assert.deepEqual(uncovered(neu), []);
  assert.equal(r.sweeps, 1);
  assert.equal(r.closed, 0);
  assert.ok([...neu.set].every((id) => neu.journal.get(id)?.status === 'done'), 'every item processed, none closed');
});

test('scenario 2, item leaves the set: old skips the item moved over the page border, new catches it', () => {
  const old = world(ids(9), { onPage: leaveSet });
  runChain(old, 'old');
  assert.ok(uncovered(old).length > 0, 'old behaviour: an item moved back over the page border has no outcome');

  const neu = world(ids(9), { onPage: leaveSet });
  const r = runChain(neu, 'new');
  assert.deepEqual(uncovered(neu), []);
  assert.equal(r.closed, 0);
  assert.equal(neu.set.includes('i010'), false);
});

test('scenario 3, page attempts used up: transient -> processed in the sweep; persistent -> CHAIN_NOT_REACHED per item', () => {
  const old = world(ids(9), { brokenPages: new Set([3]) });
  runChain(old, 'old');
  assert.equal(uncovered(old).length, 3, 'old behaviour: the three items of the skipped page have no outcome');

  // transient: the page answers again after the first pass
  const transient = world(ids(9), { brokenPages: new Set([3]) });
  let calls = 0;
  transient.onPage = (offset, w) => { if (offset === 3 && ++calls > MAX_PAGE_ATTEMPTS) w.brokenPages.clear(); };
  const r1 = runChain(transient, 'new');
  assert.deepEqual(uncovered(transient), []);
  assert.equal(r1.closed, 0);

  // persistent: still broken in the sweep -> each item gets its own named problem, nothing silently complete
  const persistent = world(ids(9), { brokenPages: new Set([3]) });
  const r2 = runChain(persistent, 'new');
  assert.equal(r2.sweeps, 1);
  assert.equal(r2.closed, 3);
  assert.deepEqual(uncovered(persistent), []);
  const closed = [...persistent.journal.entries()].filter(([, v]) => v.code === 'chain_not_reached').map(([k]) => k);
  assert.deepEqual(closed.sort(), ['i013', 'i014', 'i015']);
});

test('the sweep does not send items with an outcome again (the claim skips them)', () => {
  const w = world(ids(9), { onPage: addBeforeOffset });
  runChain(w, 'new');
  assert.equal(w.sent.size, 10);
  assert.ok([...w.sent.values()].every((n) => n === 1), 'each item sent to the source once');
});

test('nothing left: no sweep, the chain completes at the end of its pages as before', () => {
  const w = world(ids(9));
  const r = runChain(w, 'new');
  assert.equal(r.sweeps, 0);
  assert.equal(w.workerCalls, 3);
});
