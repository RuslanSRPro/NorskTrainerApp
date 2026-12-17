// supabase/functions/ai-enrichment-worker/ai-lease.ts
// C-1217-14: leases in the database (private.d10_ai_lease_v1), each with its own token and a limited term.
//  - 'high_review': two places for the whole project. The limit of two was counted inside one call only: a page runs four
//    calls at once and several jobs run at the same time. Waiting for a place is no attempt and no counted wait.
//  - 'work': one handler at a time generates one card (the key holds the job, the card, the basis, the fields). The review
//    itself is locked by its continuation row (review-continuation.ts): job, card, path, basis, fields, rules, proposal.
// A handler that hangs loses its lease when the term ends; a late one cannot release or keep a lease that is no longer its own.
import { AsyncLocalStorage } from 'node:async_hooks';

type Rpc = (name: string, args: Record<string, unknown>) => PromiseLike<{ data: any; error: any }>;
export type Lease = { key: string; token: string };
export type LeaseKind = 'high_review' | 'work';
export const WORK_LEASE_TTL_S = 120;
const HIGH_SLOT_MARGIN_S = 15;   // the model call is aborted before its place can be given to another one

export function leaseStore(rpc: Rpc) {
  const call = async (name: string, args: Record<string, unknown>) => {
    const { data, error } = await rpc(name, args);
    if (error) throw new Error(`${name}: ${error.message ?? JSON.stringify(error)}`);
    return data;
  };
  return {
    acquire: async (kind: LeaseKind, key: string | null, ttlS: number): Promise<{ lease?: Lease; retryAfterS: number }> => {
      const token = crypto.randomUUID();
      const a = await call('d10_ai_lease_acquire_v1', { p_kind: kind, p_key: key, p_token: token, p_ttl_s: ttlS });
      if (a?.acquired === true && typeof a.key === 'string') return { lease: { key: a.key, token }, retryAfterS: 0 };
      if (a?.acquired === false) return { retryAfterS: Math.max(1, Number(a.retry_after_s) || 1) };
      throw new Error('d10_ai_lease_acquire_v1: no answer');   // never «free» by default
    },
    /** still ours? then the term starts again; false = another handler took it over or it was given back */
    keep: async (l: Lease, ttlS: number): Promise<boolean> => (await call('d10_ai_lease_keep_v1', { p_key: l.key, p_token: l.token, p_ttl_s: ttlS })) === true,
    release: async (l: Lease): Promise<boolean> => (await call('d10_ai_lease_release_v1', { p_key: l.key, p_token: l.token })) === true,
  };
}
export type LeaseStore = ReturnType<typeof leaseStore>;

// C-1217-16: noPlace = a review of this request already waited for a place until the time was over: the reviews behind it in the
// queue of the request were not started for the same reason, not for lack of time of their own
const scope = new AsyncLocalStorage<{ store: LeaseStore; noPlace: boolean }>();
/** the leases of this request; an outer scope stays */
export const withAiLeases = <T>(store: LeaseStore, fn: () => Promise<T>): Promise<T> => scope.getStore() ? fn() : scope.run({ store, noPlace: false }, fn);

export const highSlotPoll = { ms: 1500 };
export type SlotResult<T> = { value: T; notStarted?: undefined } | { notStarted: 'budget' | 'slot'; detail: string };
/** Runs one high review on one of the two places of the project. window() = may it still start, and its time limit. */
export async function onHighSlot<T>(window: () => { start: boolean; timeoutMs: number }, run: (timeoutMs: number) => Promise<T>): Promise<SlotResult<T>> {
  const request = scope.getStore();
  if (!request) throw new Error('AI_HIGH_SLOT_SCOPE_MISSING: a high review without the project limit');
  const { store } = request;
  let waited = request.noPlace;
  for (;;) {
    const w = window();
    if (!w.start) { request.noPlace ||= waited; return { notStarted: waited ? 'slot' : 'budget', detail: waited ? 'both places for high reviews were taken' : 'too little time left in this call' }; }
    let got: Awaited<ReturnType<LeaseStore['acquire']>>;
    try { got = await store.acquire('high_review', null, Math.ceil(w.timeoutMs / 1000) + HIGH_SLOT_MARGIN_S); }
    catch (e) { return { notStarted: 'budget', detail: `the project limit of high reviews could not be read: ${String((e as any)?.message ?? e).slice(0, 160)}` }; }
    if (got.lease) {
      try {
        const now = window();   // the database took its time too
        if (!now.start) return { notStarted: 'budget', detail: 'too little time left in this call' };
        return { value: await run(Math.min(now.timeoutMs, w.timeoutMs)) };
      } finally {
        try { await store.release(got.lease); } catch (e) { console.warn('high review place not given back (its term ends by itself)', String(e)); }
      }
    }
    waited = true;
    await new Promise((r) => setTimeout(r, highSlotPoll.ms));
  }
}
