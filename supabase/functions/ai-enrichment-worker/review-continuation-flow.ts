// supabase/functions/ai-enrichment-worker/review-continuation-flow.ts
// C-1207-08 (decided 08.12.2026): the caller side of the review continuation (review-continuation.ts), used by the batch
// path and G7 of ai-enrichment-worker. reviewExpressions only decides the risk and reviews; these helpers keep the
// proposal of a deferred review and the accepted verdict before the publish; the caller closes the row after a
// confirmed write. Diagnostic and dry runs never come here (continuationEnabled).
import { throwIfSourceDeferred } from '../_shared/source-request.ts';
import { AI_REVIEW_PROTOCOL_ERROR } from './review-protocol.ts';
import { RISK_REVIEWER, EXPRESSION_POLICY } from './expression-ai.ts';
import { QUALITY_VERSION, REVIEW_POLICY_VERSION } from './pos-sense-guard.ts';
import { OPENAI_WORD_MODEL } from './openai-json.ts';
import { reviewDeferral, deferredDecision, AI_REVIEW_TIMEOUT } from './review-risk.ts';
import { repeatedRefusedTranslation, repeatedRefusalDecision } from './refused-translations.ts';   // C-1207-11
import { continuationIdentity, rowIntact, proposalSha, afterDeferral, type ContinuationStore, type ContinuationRow,
  type ContinuationIdentity, type ContinuationPath } from './review-continuation.ts';

// C-1217-14: what the row already holds besides the verdict: a provisional refusal (judged once more without the English) and
// the finished highlight repair. verdict = saved in this call, the moment it arrived.
export type SavedRepair = { answer?: unknown; review?: unknown; trace?: Record<string, unknown> };
export type KeptReview = { row: ContinuationRow; ident: ContinuationIdentity; interim?: { decision: string; evidence: Record<string, unknown> };
  repair?: SavedRepair; verdict?: { decision: string | null; evidence: Record<string, unknown> } };
function keptOf(row: ContinuationRow, ident: ContinuationIdentity): KeptReview {
  const e = row.review_evidence;
  if (row.status === 'open' && e?.interim_refusal?.decision) return { row, ident, interim: e.interim_refusal };
  if (row.status === 'reviewed' && e?.saved_repair) { const { saved_repair, ...review } = e; return { row: { ...row, review_evidence: review }, ident, repair: saved_repair }; }
  return { row, ident };
}
const heldByAnother = (row: { claimed_until?: string | null }) => {
  const left = row.claimed_until ? Math.max(1, Math.ceil((Date.parse(row.claimed_until) - Date.now()) / 1000)) : 60;
  return deferredDecision('claimed', `another call is reviewing this proposal; retry_after_s=${left}`);
};
// C-1217-14: the review is reserved BEFORE it is paid for. The row holds exactly this check (job, card, path, basis, fields,
// rules, reviewer, proposal): a second handler gets «claimed» and pays nothing, another check of the same card is not blocked,
// and a generated proposal is already stored when the call is cut off. Without a reservation no review starts.
export async function reserveReviews(store: ContinuationStore, token: string, items: Array<{ ref: number;
  candidate: { jobId?: string | null; kind: string; id: string; lemma: string; selectedContext?: string | null; generationRequests?: unknown[] };
  path: ContinuationPath; missing: string[]; proposal: any }>, kept: Map<number, KeptReview>):
  Promise<{ out: Map<number, string>; refused: Map<number, { code: string; evidence: unknown }> }> {
  const out = new Map<number, string>(), refused = new Map<number, { code: string; evidence: unknown }>();
  await Promise.all(items.filter((it) => !kept.has(it.ref)).map(async (it) => {
    try {
      const ident = await continuationIdentityFor(it.candidate, it.path, it.missing);
      const row = await store.open(ident, { proposal: it.proposal, context: it.candidate.selectedContext ?? null,
        generationRequests: it.candidate.generationRequests ?? [],
        senseRefs: Array.isArray(it.proposal?.sense_refs) ? it.proposal.sense_refs.map(String) : [] }, token);
      if (row.claimed === true) { kept.set(it.ref, keptOf(row, ident)); return; }
      if (row.status !== 'open' && row.status !== 'reviewed') {   // refused already in this job: no second payment
        const old = await store.refusal(ident, it.proposal);
        if (old?.refusal_code) { refused.set(it.ref, { code: old.refusal_code, evidence: old.review_evidence ?? null }); return; }
      }
      out.set(it.ref, heldByAnother(row));
    } catch (e) { throwIfSourceDeferred();
      out.set(it.ref, deferredDecision('budget', `the review could not be reserved, it was not started: ${String((e as any)?.message ?? e).slice(0, 200)}`));
    }
  }));
  return { out, refused };
}
// C-1217-14: every verdict is written the moment it arrives, not after the whole group: the next review of the group may be
// cut off. done() must be awaited before the rows are settled. A write that fails is repeated by settleContinuations.
export function verdictSaver(store: ContinuationStore, token: string, kept: Map<number, KeptReview>, exampleOnly: (code: string) => boolean = () => false) {
  const writes: Promise<void>[] = [];
  const onVerdict = (ref: number, decision: string | null, evidence: Record<string, unknown>, provisional = false) => {
    const k = kept.get(ref);
    if (!k || k.row.claimed !== true) return;
    if (decision !== null && !isSemanticRefusal(decision)) return;   // a deferral or an unreadable answer is no verdict
    writes.push((async () => {
      try {
        if (decision === null) { if (await store.reviewed(k.row.id, token, evidence)) k.verdict = { decision, evidence }; }
        else if (provisional) await store.interim(k.row.id, token, { interim_refusal: { decision, evidence } });
        else if (await store.refused(k.row.id, token, decision, { ...evidence, ...(exampleOnly(decision) ? { example_refusal: true } : {}) })) {
          k.verdict = { decision, evidence }; k.row.refusal_code = decision;
        }
      } catch (e) { console.warn('ai-enrichment-worker: verdict not saved at once', k.row.id, String(e)); }
    })());
  };
  return { onVerdict, done: async () => { await Promise.all(writes.splice(0)); throwIfSourceDeferred(); } };
}
export const interimOf = (kept: Map<number, KeptReview>) => new Map([...kept].flatMap(([ref, k]) => k.interim ? [[ref, k.interim] as const] : []));
// C-1217-14: the result of the highlight repair (paid too) is kept with the verdict: a failed publication does not repeat it
export async function saveRepair(store: ContinuationStore, token: string, k: KeptReview, review: unknown, repair: SavedRepair): Promise<void> {
  k.repair = repair;
  try { await store.reviewed(k.row.id, token, { ...(review ?? {}) as Record<string, unknown>, saved_repair: repair }); }
  catch (e) { throwIfSourceDeferred(); console.warn('ai-enrichment-worker: highlight repair not kept', k.row.id, String(e)); }
}
export const deferredItemError = (c: { kind: string; id: string; lemma: string }, decision: string) =>
  ({ kind: c.kind, id: c.id, lemma: c.lemma, error: decision });
// the final technical outcome: not retryable (d10-enrichment-residue-policy), not a refusal, nothing retired
export const reviewTimeoutError = (c: { kind: string; id: string; lemma: string }, timeouts: number) =>
  ({ kind: c.kind, id: c.id, lemma: c.lemma, error: `${AI_REVIEW_TIMEOUT}: ${timeouts} review timeouts of the same proposal - ` +
    'a technical failure, not a refusal; nothing written, the existing content is kept' });
export function continuationIdentityFor(c: { jobId?: string | null; kind: string; id: string; selectedContext?: string | null },
  path: ContinuationPath, missing: string[]) {
  return continuationIdentity({ jobId: c.jobId!, entityKind: c.kind, entityId: c.id, path, context: c.selectedContext ?? null,
    missing, ...verdictRules(c.kind) });
}
// C-1215-02: the rules a verdict was made by. A word has its own rules version and two reviewers (the first attempt and
// the retry); a verdict of either one belongs to the same proposal, so both are named in one identity.
function verdictRules(kind: string): { policy: string; reviewer: Record<string, unknown> } {
  return kind === 'lexeme'
    ? { policy: `${QUALITY_VERSION}/${REVIEW_POLICY_VERSION}`, reviewer: { kind: 'word',
        first: OPENAI_WORD_MODEL, retry: OPENAI_WORD_MODEL }   // C-1218-08 (a kept verdict of Gemini is no verdict of today's reviewer)
      }
    : { policy: EXPRESSION_POLICY,
        reviewer: { provider: RISK_REVIEWER.provider, model: RISK_REVIEWER.model, effort: RISK_REVIEWER.effort ?? null } };
}
// a kept row of this item: used when intact and (for G7) of the same proposal; claimed for this call or left alone
export async function resumeContinuation(store: ContinuationStore, token: string,
  c: { jobId?: string | null; kind: string; id: string; selectedContext?: string | null }, path: ContinuationPath,
  missing: string[], currentProposal?: unknown): Promise<{ kept?: KeptReview; skip?: string }> {
  const ident = await continuationIdentityFor(c, path, missing);
  const row = await store.find(ident);
  if (!row) {
    // C-1215-03: no live row does not mean no verdict. A published verdict is closed; a call that died, or a content this
    // job does not recognise as its own, came back here, paid for the same review and then found the closed row (slå av,
    // 14.12.2026: 11 high reviews in one job). The same proposal on the same basis takes its verdict, without a model.
    if (currentProposal !== undefined) {
      const again = await store.reuse(ident, currentProposal, token);
      if (again && await rowIntact(again)) { again.claimed = true; return { kept: keptOf(again, ident) }; }
    }
    // C-1207-18: a changed basis makes the old continuation of this card inapplicable - it is closed, never published
    try { await store.supersedeStale(ident); } catch (e) { throwIfSourceDeferred(); console.warn('continuation supersede failed', String(e)); }
    return {};
  }
  if (!(await rowIntact(row)) || (currentProposal !== undefined && row.proposal_sha !== await proposalSha(currentProposal))) {
    await store.close(row.id, token, 'superseded', 'the proposal changed or the row is not intact');
    return {};
  }
  if (!(await store.claim(row.id, token))) {
    // C-1207-10: the retry waits for the other call's claim (the batch worker reads retry_after_s; no attempt is spent)
    return { skip: heldByAnother(row) };
  }
  row.claimed = true;
  return { kept: keptOf(row, ident) };
}
// C-1207-18: right before the publish of a kept verdict. 1) the row is still ours (live claim, extended) and of the
// reviewed basis; 2) the CURRENT basis, read again from the database now, is the basis this call reviewed
// (basisUnchanged: the caller rebuilds the source context and compares its fingerprint). A changed basis closes the row
// as superseded (the old verdict is never published); a failed re-read releases it (retried). null = write.
export type PublishBlock = 'not_owner' | 'basis_changed' | 'basis_unknown';
export async function confirmBeforePublish(store: ContinuationStore, token: string, k: KeptReview,
  basisUnchanged: () => Promise<boolean>): Promise<PublishBlock | null> {
  try { if (!(await store.confirm(k.row.id, token, k.ident.contextSha))) return 'not_owner'; }
  catch (e) { throwIfSourceDeferred(); console.warn('continuation confirm failed', String(e)); return 'not_owner'; }
  let same: boolean;
  try { same = await basisUnchanged(); }
  catch (e) { throwIfSourceDeferred(); console.warn('basis re-read failed', String(e));
    try { await store.release(k.row.id, token, false); } catch { throwIfSourceDeferred(); }
    return 'basis_unknown'; }
  if (same) return null;
  try { await store.close(k.row.id, token, 'superseded', 'the basis changed during the review'); }
  catch (e) { throwIfSourceDeferred(); console.warn('continuation supersede failed', String(e)); }
  return 'basis_changed';
}
export const publishBlockedError = (c: { kind: string; id: string; lemma: string }, why: PublishBlock) =>
  deferredItemError(c, why === 'not_owner'
    ? deferredDecision('claimed', 'the continuation is no longer ours; retry_after_s=30')
    : why === 'basis_changed'   // C-1215-03: the review is paid for - a counted attempt (3), not a free wait (8)
      ? deferredDecision('error', 'the basis changed during the review - the verdict is not published, the item is reviewed again on the current basis')
      : deferredDecision('budget', 'the current basis could not be read again - nothing written'));
// C-1207-19: the guarded publication refused to write. The item is retried (a deferral, never a refusal):
//   basis_changed - the basis changed after the review read it: the kept verdict is closed (superseded), reviewed again;
//   basis_busy    - a writer of the basis was running: the kept verdict is given back and reused in the next call;
//   not_owner     - the continuation is held by another call: nothing of ours to touch.
export const guardDeferredError = (c: { kind: string; id: string; lemma: string }, guard: 'basis_changed' | 'not_owner' | 'basis_busy') =>
  deferredItemError(c, guard === 'not_owner'
    ? deferredDecision('claimed', 'the continuation is held by another call (checked in the publication); retry_after_s=30')
    : guard === 'basis_changed'   // C-1215-03: paid for - a counted attempt
      ? deferredDecision('error', 'the basis changed after the review read it (checked in the publication) - nothing written, reviewed again on the current basis')
      : deferredDecision('budget', 'a writer of the basis was running - the publication gave way, nothing written'));
export async function afterGuardFailure(store: ContinuationStore, token: string, k: KeptReview | undefined,
  guard: 'basis_changed' | 'not_owner' | 'basis_busy'): Promise<void> {
  if (!k || guard === 'not_owner') return;
  try {
    if (guard === 'basis_changed') await store.close(k.row.id, token, 'superseded', 'the basis changed before the publication');
    else await store.release(k.row.id, token, false);
  } catch (e) { throwIfSourceDeferred(); console.warn('continuation after a refused publication', String(e)); }
}
// C-1207-20: G7 refused exactly this old example (an example-only reason, the translation may still be good). The
// refusal is kept for the WITH-example identity and proposal (job, card, basis, fields, rules, reviewer; the proposal
// holds the example text and highlights): rememberedRefusal finds it in a later call of this job, so that example is
// never reviewed (or published as kept) again here; a repaired example or other highlights is another proposal.
// Kept BEFORE the translation-only review, which may be deferred. Returns false when another call holds the row.
export async function rememberExampleRefusal(store: ContinuationStore, token: string,
  c: { jobId?: string | null; kind: string; id: string; lemma: string; selectedContext?: string | null; generationRequests?: unknown[] },
  missing: string[], proposal: any, code: string, evidence: unknown, kept?: KeptReview): Promise<boolean> {
  const ident = await continuationIdentityFor(c, 'g7', missing);
  const row = kept && kept.ident.prefixKey === ident.prefixKey && kept.row.proposal_sha === await proposalSha(proposal)
    ? kept.row
    : await store.open(ident, { proposal, context: c.selectedContext ?? null, generationRequests: c.generationRequests ?? [],
        senseRefs: Array.isArray(proposal?.sense_refs) ? proposal.sense_refs.map(String) : [] }, token);
  if (row.refusal_code) return true;   // C-1217-14: saved when it arrived
  if (row.claimed === false) return false;
  return await store.refused(row.id, token, code, { ...((evidence ?? {}) as Record<string, unknown>), example_refusal: true });
}
export type SettleItem = { ref: number; candidate: { jobId?: string | null; kind: string; id: string; lemma: string;
  selectedContext?: string | null; generationRequests?: unknown[]; qualityReview?: unknown }; path: ContinuationPath;
  missing: string[]; proposal: any; risky: boolean; decision: string | null | undefined; kept?: KeptReview;
  // C-1207-10: the evidence of a refusal (G7 keeps a semantic refusal of exactly this proposal and basis)
  refusalEvidence?: unknown };
// after the review: a deferred risky item keeps its proposal (and leaves this call), an accepted one keeps its verdict
// before the publish, a refused one closes its row. A database error never counts as a review timeout.
export async function settleContinuations(store: ContinuationStore, token: string, items: SettleItem[],
  errors: Record<string, unknown>[]): Promise<{ out: Set<number>; accepted: Map<number, KeptReview> }> {
  const out = new Set<number>(), accepted = new Map<number, KeptReview>();
  for (const it of items) {
    if (!it.risky && !it.kept) continue;
    const cause = reviewDeferral(it.decision);
    let row = it.kept?.row;
    if (row?.refusal_code && !cause) continue;   // C-1217-14: the refusal was saved when it arrived, the row is closed
    try {
      const ident = it.kept?.ident ?? await continuationIdentityFor(it.candidate, it.path, it.missing);
      const open = () => store.open(ident, { proposal: it.proposal, context: it.candidate.selectedContext ?? null,
        generationRequests: it.candidate.generationRequests ?? [],
        senseRefs: Array.isArray(it.proposal?.sense_refs) ? it.proposal.sense_refs.map(String) : [] }, token);
      if (cause) {
        if (!row) row = await open();
        out.add(it.ref);
        if (row.claimed === false) {
          // C-1215-03: only a review that was not started is a free wait; a failed or timed out one is a counted attempt
          errors.push(deferredItemError(it.candidate, cause === 'budget' || cause === 'slot' || cause === 'claimed' ? deferredDecision('claimed', 'another call holds this proposal')
            : deferredDecision('error', `the review did not finish (${cause}) and another call holds this proposal`)));
          continue;
        }
        const after = await afterDeferral(store, row.id, token, cause);
        errors.push(after.final ? reviewTimeoutError(it.candidate, after.timeouts) : deferredItemError(it.candidate, it.decision!));
      } else if (it.decision === null) {
        if (!row) row = await open();
        // C-1212-03: required reviews must leave via accepted or out, never the ordinary unowned path.
        if (row.claimed !== true) {
          out.add(it.ref);
          // C-1215-03: the review is paid for - a counted attempt, never one of the eight free waits
          errors.push(deferredItemError(it.candidate, deferredDecision('error', 'no confirmed claim for this paid verdict')));
          continue;
        }
        if (!await store.reviewed(row.id, token, { ...(it.candidate.qualityReview ?? {}) as Record<string, unknown>, ...(it.kept?.repair ? { saved_repair: it.kept.repair } : {}) })) {
          throw new Error('continuation verdict was not confirmed');
        }
        accepted.set(it.ref, { ...it.kept, row, ident });
      } else if ((it.path === 'g7' || it.path === 'generation') && isSemanticRefusal(it.decision)) {
        // C-1207-10: a semantic refusal of the old translation is kept for this proposal and basis - the next call goes
        // straight to generation; a protocol error, a timeout or a lack of time never becomes such a refusal
        if (!row) row = await open();
        if (row.claimed !== false) await store.refused(row.id, token, String(it.decision), it.refusalEvidence ?? {});
      } else if (row) {
        await store.close(row.id, token, 'closed', `refused: ${String(it.decision).slice(0, 200)}`);
      }
    } catch (e) { throwIfSourceDeferred();
      if (cause) {
        out.add(it.ref);
        errors.push(deferredItemError(it.candidate, `${it.decision} [continuation not kept: ${String(e).slice(0, 160)}]`));
      } else if (it.decision === null) {
        out.add(it.ref);
        errors.push(deferredItemError(it.candidate, deferredDecision('error', 'could not confirm continuation verdict')));
        if (row?.claimed === true) {
          try { await store.release(row.id, token, false); }
          catch (releaseError) { throwIfSourceDeferred(); console.warn('verdict release failed', it.candidate.id, String(releaseError)); }
        }
      } else console.warn('ai-enrichment-worker: review continuation', it.candidate.id, String(e));
    }
  }
  return { out, accepted };
}

// C-1207-10: a review verdict about the content itself (not a deferral, not a protocol error of the model answer)
export function isSemanticRefusal(decision: string | null | undefined): decision is string {
  return typeof decision === 'string' && decision.length > 0 && reviewDeferral(decision) === null &&
    !decision.startsWith(AI_REVIEW_PROTOCOL_ERROR) && !/REVIEW_MISSING|^(?:\w*Error): /.test(decision);   // C-1215-02: an exception text is no verdict
}
/** C-1207-11: the generated answer repeats a translation already refused for this card, basis and senses in this job. */
export async function repeatedRefusal(store: ContinuationStore,
  c: { jobId?: string | null; kind: string; id: string; selectedContext?: string | null }, missing: string[],
  answer: unknown): Promise<{ code: string; evidence: unknown } | null> {
  const refused = await store.refusedTranslations(await continuationIdentityFor(c, 'generation', missing));
  const hit = repeatedRefusedTranslation(answer, refused);
  return hit ? repeatedRefusalDecision(hit) : null;
}
/** C-1207-10: the kept semantic G7 refusal of exactly this old proposal and basis (code + evidence), or null. */
export async function rememberedRefusal(store: ContinuationStore,
  c: { jobId?: string | null; kind: string; id: string; selectedContext?: string | null }, missing: string[],
  proposal: unknown, path: ContinuationPath = 'g7'): Promise<{ code: string; evidence: unknown } | null> {
  const row = await store.refusal(await continuationIdentityFor(c, path, missing), proposal);
  return row?.refusal_code ? { code: row.refusal_code, evidence: row.review_evidence ?? null } : null;
}
// C-1215-02: the refusal of exactly one old example for one card translation and basis. The key holds the basis and the
// translation, not the whole prompt: the next call of the job asks for the example alone (the translation is already
// published), its prompt differs, the example and what it was judged against do not.
type ExampleVerdict = { context: Record<string, unknown>; proposal: Record<string, unknown> };
const exampleIdentity = (c: { jobId?: string | null; kind: string; id: string; basisSha?: string | null }, v: ExampleVerdict) =>
  continuationIdentityFor({ ...c, selectedContext: JSON.stringify({ ...v.context, basis_sha: c.basisSha }) }, 'g7', ['example']);
export async function rememberOldExampleRefusal(store: ContinuationStore, token: string,
  c: { jobId?: string | null; kind: string; id: string; basisSha?: string | null }, v: ExampleVerdict | null, code: string,
  evidence: unknown): Promise<boolean> {
  if (!v || !c.basisSha || !isSemanticRefusal(code)) return false;
  const row = await store.open(await exampleIdentity(c, v), { proposal: v.proposal, context: { ...v.context, basis_sha: c.basisSha } }, token);
  return row.claimed === true && await store.refused(row.id, token, code, evidence ?? {});
}
export async function rememberedOldExampleRefusal(store: ContinuationStore,
  c: { jobId?: string | null; kind: string; id: string; basisSha?: string | null }, v: ExampleVerdict | null):
  Promise<{ code: string; evidence: unknown } | null> {
  if (!v || !c.basisSha) return null;
  const row = await store.refusal(await exampleIdentity(c, v), v.proposal);
  return row?.refusal_code ? { code: row.refusal_code, evidence: row.review_evidence ?? null } : null;
}
/** C-1215-02: whether a verdict / proposal of this job waits for exactly these fields of the card (nothing is claimed) */
export async function hasLiveContinuation(store: ContinuationStore, c: { jobId?: string | null; kind: string; id: string;
  selectedContext?: string | null }, path: ContinuationPath, missing: string[]): Promise<boolean> {
  return (await store.find(await continuationIdentityFor(c, path, missing))) !== null;
}
