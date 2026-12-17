// supabase/functions/ai-enrichment-worker/review-continuation.ts
// C-1207-08 (decided 08.12.2026): the continuation of a risky expression review across calls. reviewExpressions only
// decides the risk and reviews; the CALLER (the batch path and G7 of processCandidatesBatch) keeps the proposal here
// when the high review was deferred, and the verdict when it was accepted, so
//  - the next call reviews the SAME proposal (no new generation) and a slow item is not lost;
//  - a failed publish after an accepted verdict does not repeat the review (the verdict is reused);
//  - two calls never review the same proposal at once (a claim for a limited time);
//  - only real review timeouts count towards the limit (CONTINUATION_TIMEOUT_LIMIT); a deferral for lack of time,
//    a claim held by another call or a database error do not.
// The key binds the job, the card, the path, the basis (context), missing, the policy, the reviewer and the proposal
// itself; the row keeps the basis, the proposal and the generation history - the published answer is provably the
// reviewed one. Diagnostic and dry runs never touch it (continuationEnabled).
import type { DeferCause } from './review-risk.ts';
import type { RefusedTranslation } from './refused-translations.ts';
// C-1217-14: the review is claimed BEFORE it is paid for; the longest one (65 s low, 60 s high) started at the end of the long
// call (70 s) still ends inside the term, so its verdict is saved. A hung handler holds the review no longer than this.
export const CONTINUATION_CLAIM_TTL_S = 150;
export const CONTINUATION_TIMEOUT_LIMIT = 2;
// C-1217-14: 'example' = the new example judged alone after its translation was refused (kept for the next attempt)
export type ContinuationPath = 'generation' | 'g7' | 'example';
export type ContinuationIdentity = { prefixKey: string; contextSha: string; jobId: string; entityKind: string;
  entityId: string; path: ContinuationPath; missing: string[]; policy: string; reviewer: Record<string, unknown> };
export type ContinuationRow = { id: string; status: string; proposal: any; proposal_sha: string; context: any;
  generation_requests: unknown[]; timeout_count: number; review_decision: string | null; review_evidence: any;
  claimed?: boolean; claimed_until?: string | null; refusal_code?: string | null };
type Rpc = (name: string, args: Record<string, unknown>) => PromiseLike<{ data: any; error: any }>;

export function canonicalJson(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(',')}]`;
  if (value && typeof value === 'object') {
    return `{${Object.keys(value as any).filter(k => (value as any)[k] !== undefined).sort()
      .map(k => `${JSON.stringify(k)}:${canonicalJson((value as any)[k])}`).join(',')}}`;
  }
  return JSON.stringify(value ?? null);
}
export async function sha256Hex(text: string): Promise<string> {
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return Array.from(new Uint8Array(bytes)).map(b => b.toString(16).padStart(2, '0')).join('');
}
const parsed = (context: unknown) => { try { return typeof context === 'string' ? JSON.parse(context) : context; } catch { return context; } };
export const proposalSha = (proposal: unknown) => sha256Hex(canonicalJson(proposal));

export async function continuationIdentity(i: { jobId: string; entityKind: string; entityId: string; path: ContinuationPath;
  context: unknown; missing: string[]; policy: string; reviewer: Record<string, unknown> }): Promise<ContinuationIdentity> {
  const contextSha = await sha256Hex(canonicalJson(parsed(i.context)));
  const missing = [...i.missing].sort();
  const prefixKey = await sha256Hex(canonicalJson([i.jobId, i.entityKind, i.entityId, i.path, contextSha, missing, i.policy, i.reviewer]));
  return { prefixKey, contextSha, jobId: i.jobId, entityKind: i.entityKind, entityId: i.entityId, path: i.path, missing,
    policy: i.policy, reviewer: i.reviewer };
}

/** Continuation only for a real job run: never in a dry run, a diagnostic run or without a job. */
export function continuationEnabled(candidate: { jobId?: string | null; diagnoseOnly?: boolean }, dryRun: boolean): boolean {
  return !dryRun && candidate.diagnoseOnly !== true && typeof candidate.jobId === 'string' && candidate.jobId.length > 0;
}

/** A stored row is used only when its proposal still has its own fingerprint. */
export async function rowIntact(row: ContinuationRow | null): Promise<boolean> {
  return !!row && row.proposal !== undefined && (await proposalSha(row.proposal)) === row.proposal_sha;
}

export function continuationStore(rpc: Rpc) {
  const call = async (name: string, args: Record<string, unknown>) => {
    const { data, error } = await rpc(name, args);
    if (error) throw new Error(`${name}: ${error.message ?? JSON.stringify(error)}`);
    return data;
  };
  return {
    /** the open or reviewed row of this identity (latest), or null */
    find: async (id: ContinuationIdentity): Promise<ContinuationRow | null> =>
      (await call('d10_ai_review_continuation_find_v1', { p_prefix_key: id.prefixKey })) ?? null,
    /** stores the proposal (once per key) and claims it for this call; claimed false = another call holds it */
    open: async (id: ContinuationIdentity, p: { proposal: unknown; context: unknown; generationRequests?: unknown[];
      senseRefs?: string[] }, token: string): Promise<ContinuationRow> => {
      const sha = await proposalSha(p.proposal);
      return await call('d10_ai_review_continuation_open_v1', { p_row: {
        job_id: id.jobId, entity_kind: id.entityKind, entity_id: id.entityId, path: id.path, prefix_key: id.prefixKey,
        continuation_key: `${id.prefixKey}:${sha}`, context_sha: id.contextSha, missing: id.missing, policy_version: id.policy,
        reviewer: id.reviewer, sense_refs: p.senseRefs ?? [], proposal_sha: sha, proposal: p.proposal,
        context: parsed(p.context), generation_requests: p.generationRequests ?? [] }, p_token: token, p_ttl_s: CONTINUATION_CLAIM_TTL_S });
    },
    /** C-1215-03: the accepted verdict this job already has about exactly this proposal and basis although its row is closed
     *  (published, replaced, or its item ended): taken again as 'reviewed' and claimed, so it is not paid for again */
    reuse: async (id: ContinuationIdentity, proposal: unknown, token: string): Promise<ContinuationRow | null> =>
      (await call('d10_ai_review_continuation_reuse_v1', { p_prefix_key: id.prefixKey, p_proposal_sha: await proposalSha(proposal),
        p_token: token, p_ttl_s: CONTINUATION_CLAIM_TTL_S })) ?? null,
    claim: async (rowId: string, token: string): Promise<boolean> =>
      (await call('d10_ai_review_continuation_claim_v1', { p_id: rowId, p_token: token, p_ttl_s: CONTINUATION_CLAIM_TTL_S })) === true,
    /** C-1207-18: before the publish - the claim is still OURS and live, the basis is the reviewed one (extends the claim) */
    confirm: async (rowId: string, token: string, contextSha: string): Promise<boolean> =>
      (await call('d10_ai_review_continuation_confirm_v1', { p_id: rowId, p_token: token, p_context_sha: contextSha,
        p_ttl_s: CONTINUATION_CLAIM_TTL_S })) === true,
    /** C-1207-18: continuations of an OLDER basis of the same card/path/fields that nobody holds are closed (superseded) */
    supersedeStale: async (id: ContinuationIdentity): Promise<number> =>
      Number(await call('d10_ai_review_continuation_supersede_stale_v1', { p_job_id: id.jobId, p_entity_kind: id.entityKind,
        p_entity_id: id.entityId, p_path: id.path, p_missing: id.missing, p_policy: id.policy, p_reviewer: id.reviewer,
        p_context_sha: id.contextSha })),
    /** the accepted verdict, kept before the publish (a failed publish reuses it) */
    reviewed: async (rowId: string, token: string, evidence: unknown): Promise<boolean> =>
      (await call('d10_ai_review_continuation_reviewed_v1', { p_id: rowId, p_token: token, p_evidence: evidence ?? {} })) === true,
    /** C-1217-14: a paid refusal that is judged once more without the Lexin English; the row stays open and ours */
    interim: async (rowId: string, token: string, evidence: unknown): Promise<boolean> =>
      (await call('d10_ai_review_continuation_interim_v1', { p_id: rowId, p_token: token, p_evidence: evidence })) === true,
    /** gives the row back; timedOut counts a real review timeout; returns the timeout count */
    release: async (rowId: string, token: string, timedOut: boolean): Promise<number> =>
      Number(await call('d10_ai_review_continuation_release_v1', { p_id: rowId, p_token: token, p_timed_out: timedOut })),
    close: async (rowId: string, token: string, status: 'closed' | 'failed' | 'superseded', note: string): Promise<boolean> =>
      (await call('d10_ai_review_continuation_close_v1', { p_id: rowId, p_token: token, p_status: status, p_note: note })) === true,
    // C-1207-10: a semantic G7 refusal of exactly this proposal and basis is kept (closed with its code and evidence)
    refused: async (rowId: string, token: string, code: string, evidence: unknown): Promise<boolean> =>
      (await call('d10_ai_review_continuation_refused_v1', { p_id: rowId, p_token: token, p_code: code, p_evidence: evidence ?? {} })) === true,
    /** C-1207-11: the translations a semantic review refused for this card, basis and rules version in this job */
    refusedTranslations: async (id: ContinuationIdentity): Promise<RefusedTranslation[]> => {
      const rows = await call('d10_ai_review_refused_translations_v1', { p_job_id: id.jobId, p_entity_id: id.entityId,
        p_context_sha: id.contextSha, p_policy: id.policy });
      return Array.isArray(rows) ? rows : [];
    },
    /** the kept semantic refusal of this identity and proposal, or null */
    refusal: async (id: ContinuationIdentity, proposal: unknown): Promise<ContinuationRow | null> =>
      (await call('d10_ai_review_continuation_refusal_v1', { p_prefix_key: id.prefixKey, p_proposal_sha: await proposalSha(proposal) })) ?? null,
  };
}
export type ContinuationStore = ReturnType<typeof continuationStore>;

/** After a deferred review: a real timeout counts; at the limit the row fails (AI_REVIEW_TIMEOUT), else it is released. */
export async function afterDeferral(store: ContinuationStore, rowId: string, token: string,
  cause: DeferCause): Promise<{ final: boolean; timeouts: number }> {
  if (cause === 'claimed') return { final: false, timeouts: 0 };   // another call holds it: nothing of ours to release
  const timeouts = await store.release(rowId, token, cause === 'timeout');
  if (cause === 'timeout' && timeouts >= CONTINUATION_TIMEOUT_LIMIT) {
    await store.close(rowId, token, 'failed', `${timeouts} review timeouts`);
    return { final: true, timeouts };
  }
  return { final: false, timeouts };
}
