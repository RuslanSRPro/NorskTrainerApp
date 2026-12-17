// C-1217-14: the leases of private.d10_ai_lease_v1 for the simulated databases of the tests - the rules of the migration
// 20261218100000 (checked against PostgreSQL itself by c1217-14-review-ownership-pg.test.mts): two places for high reviews, one
// for a key of work, a term, keep and release only with the own token. null = the function is not one of these.
export function aiLeases(now: () => number = () => Date.now()) {
  const held = new Map<string, { token: string; until: number }>();
  const rpc = (name: string, a: any): { data: any; error: any } | null => {
    if (name === 'd10_ai_lease_acquire_v1') {
      if (!a.p_token || !(a.p_ttl_s >= 1 && a.p_ttl_s <= 600)) return { data: null, error: { message: 'AI_LEASE_INVALID' } };
      const keys = a.p_kind === 'high_review' ? ['high_review:1', 'high_review:2'] : a.p_kind === 'work' && a.p_key ? [`work:${a.p_key}`] : null;
      if (!keys) return { data: null, error: { message: 'AI_LEASE_KIND_UNKNOWN' } };
      const key = keys.find((k) => !(held.get(k) && held.get(k)!.until > now()));
      if (!key) return { data: { acquired: false, retry_after_s: Math.max(1, Math.ceil((Math.min(...keys.map((k) => held.get(k)!.until)) - now()) / 1000)) }, error: null };
      held.set(key, { token: a.p_token, until: now() + a.p_ttl_s * 1000 });
      return { data: { acquired: true, key }, error: null };
    }
    const mine = held.get(a?.p_key)?.token === a?.p_token;
    if (name === 'd10_ai_lease_keep_v1') { if (mine) held.get(a.p_key)!.until = now() + a.p_ttl_s * 1000; return { data: mine, error: null }; }
    if (name === 'd10_ai_lease_release_v1') { if (mine) held.delete(a.p_key); return { data: mine, error: null }; }
    return null;
  };
  return { held, rpc };
}
import { leaseStore, withAiLeases } from '../../ai-enrichment-worker/ai-lease.ts';
/** a function called outside processCandidatesBatch, under the project's limit of high reviews as in a request */
export const leased = <A extends unknown[], R>(fn: (...a: A) => Promise<R>, leases = aiLeases()) => (...a: A): Promise<R> =>
  withAiLeases(leaseStore(async (name, args) => leases.rpc(name, args)!), () => fn(...a));
