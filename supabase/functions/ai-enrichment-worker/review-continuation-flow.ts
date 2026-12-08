// supabase/functions/ai-enrichment-worker/review-continuation-flow.ts
// C-1207-08 (decided 08.12.2026): the caller side of the review continuation (review-continuation.ts), used by the batch
// path and G7 of ai-enrichment-worker. reviewExpressions only decides the risk and reviews; these helpers keep the
// proposal of a deferred review and the accepted verdict before the publish; the caller closes the row after a
// confirmed write. Diagnostic and dry runs never come here (continuationEnabled).
import { throwIfSourceDeferred } from '../_shared/source-request.ts';
import { RISK_REVIEWER, EXPRESSION_POLICY } from './expression-ai.ts';
import { reviewDeferral, deferredDecision, AI_REVIEW_TIMEOUT } from './review-risk.ts';
import { continuationIdentity, rowIntact, proposalSha, afterDeferral, type ContinuationStore, type ContinuationRow,
  type ContinuationIdentity, type ContinuationPath } from './review-continuation.ts';

export type KeptReview = { row: ContinuationRow; ident: ContinuationIdentity };
export const deferredItemError = (c: { kind: string; id: string; lemma: string }, decision: string) =>
  ({ kind: c.kind, id: c.id, lemma: c.lemma, error: decision });
// the final technical outcome: not retryable (d10-enrichment-residue-policy), not a refusal, nothing retired
export const reviewTimeoutError = (c: { kind: string; id: string; lemma: string }, timeouts: number) =>
  ({ kind: c.kind, id: c.id, lemma: c.lemma, error: `${AI_REVIEW_TIMEOUT}: ${timeouts} review timeouts of the same proposal - ` +
    'a technical failure, not a refusal; nothing written, the existing content is kept' });
export function continuationIdentityFor(c: { jobId?: string | null; kind: string; id: string; selectedContext?: string | null },
  path: ContinuationPath, missing: string[]) {
  return continuationIdentity({ jobId: c.jobId!, entityKind: c.kind, entityId: c.id, path, context: c.selectedContext ?? null,
    missing, policy: EXPRESSION_POLICY,
    reviewer: { provider: RISK_REVIEWER.provider, model: RISK_REVIEWER.model, effort: RISK_REVIEWER.effort ?? null } });
}
// a kept row of this item: used when intact and (for G7) of the same proposal; claimed for this call or left alone
export async function resumeContinuation(store: ContinuationStore, token: string,
  c: { jobId?: string | null; kind: string; id: string; selectedContext?: string | null }, path: ContinuationPath,
  missing: string[], currentProposal?: unknown): Promise<{ kept?: KeptReview; skip?: string }> {
  const ident = await continuationIdentityFor(c, path, missing);
  const row = await store.find(ident);
  if (!row) return {};
  if (!(await rowIntact(row)) || (currentProposal !== undefined && row.proposal_sha !== await proposalSha(currentProposal))) {
    await store.close(row.id, token, 'superseded', 'the proposal changed or the row is not intact');
    return {};
  }
  if (!(await store.claim(row.id, token))) return { skip: deferredDecision('claimed', 'another call is reviewing this proposal') };
  row.claimed = true;
  return { kept: { row, ident } };
}
export type SettleItem = { ref: number; candidate: { jobId?: string | null; kind: string; id: string; lemma: string;
  selectedContext?: string | null; generationRequests?: unknown[]; qualityReview?: unknown }; path: ContinuationPath;
  missing: string[]; proposal: any; risky: boolean; decision: string | null | undefined; kept?: KeptReview };
// after the review: a deferred risky item keeps its proposal (and leaves this call), an accepted one keeps its verdict
// before the publish, a refused one closes its row. A database error never counts as a review timeout.
export async function settleContinuations(store: ContinuationStore, token: string, items: SettleItem[],
  errors: Record<string, unknown>[]): Promise<{ out: Set<number>; accepted: Map<number, KeptReview> }> {
  const out = new Set<number>(), accepted = new Map<number, KeptReview>();
  for (const it of items) {
    if (!it.risky && !it.kept) continue;
    const cause = reviewDeferral(it.decision);
    try {
      const ident = it.kept?.ident ?? await continuationIdentityFor(it.candidate, it.path, it.missing);
      let row = it.kept?.row;
      const open = () => store.open(ident, { proposal: it.proposal, context: it.candidate.selectedContext ?? null,
        generationRequests: it.candidate.generationRequests ?? [],
        senseRefs: Array.isArray(it.proposal?.sense_refs) ? it.proposal.sense_refs.map(String) : [] }, token);
      if (cause) {
        if (!row) row = await open();
        out.add(it.ref);
        if (row.claimed === false) { errors.push(deferredItemError(it.candidate, deferredDecision('claimed', 'another call holds this proposal'))); continue; }
        const after = await afterDeferral(store, row.id, token, cause);
        errors.push(after.final ? reviewTimeoutError(it.candidate, after.timeouts) : deferredItemError(it.candidate, it.decision!));
      } else if (it.decision === null) {
        if (!row) row = await open();
        if (row.claimed !== false && await store.reviewed(row.id, token, it.candidate.qualityReview ?? {})) {
          accepted.set(it.ref, { row, ident });
        }
      } else if (row) {
        await store.close(row.id, token, 'closed', `refused: ${String(it.decision).slice(0, 200)}`);
      }
    } catch (e) { throwIfSourceDeferred();
      if (cause) {
        out.add(it.ref);
        errors.push(deferredItemError(it.candidate, `${it.decision} [continuation not kept: ${String(e).slice(0, 160)}]`));
      } else console.warn('ai-enrichment-worker: review continuation', it.candidate.id, String(e));
    }
  }
  return { out, accepted };
}
