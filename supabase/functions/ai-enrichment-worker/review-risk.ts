// supabase/functions/ai-enrichment-worker/review-risk.ts
// C-1207-08 (decided 08.12.2026, experiment C-1207-07: queries 1039-1042). The expression review runs with effort high
// only for the three risky groups, and only when a translation is requested (an example-only review stays low):
//   multi_sense   - the basis has several senses (sense choice): ha godt av, the second pair «бути корисним для»
//                   passed low/medium in 2 of 3 runs and was dropped by high in 3 of 3;
//   no_definition - no own explanation (context.no_definition / unconfirmed_unit): fint skal det være;
//   kept_recheck  - an earlier AI translation is reviewed again (G7: answer.kept_translation with a requested
//                   translation).
// Everything else stays low in one batch. A high review takes 11-15 s per item (57 s for 3 at once), so each risky
// item gets its own call, at most RISK_REVIEW_MAX_PARALLEL at a time, inside the time budget of the OUTER call: a
// call that cannot finish in time is not started (deferred, the proposal is kept by the caller); a call that runs
// out of time is a technical timeout (deferred), never a semantic refusal.
export type ReviewRisk = 'multi_sense' | 'no_definition' | 'kept_recheck';
export const RISK_REVIEW_EFFORT = 'high' as const;
// the time budget of one ai-enrichment-worker call (the batch worker waits 40 s for it), from the start of the call
export const CALL_REVIEW_BUDGET_MS = 34000;
// a high review is started only with at least this much budget left (measured: 11-15 s for one item)
export const RISK_REVIEW_MIN_START_MS = 18000;
// the most one high review may take (an abort after this is a review timeout)
export const RISK_REVIEW_MAX_MS = 30000;
// kept for the write after the review
export const REVIEW_WRITE_MARGIN_MS = 4000;
export const RISK_REVIEW_MAX_PARALLEL = 2;
// a deferred review: retryable for the batch worker ("temporarily unavailable"), the item is not written
import { AsyncLocalStorage } from 'node:async_hooks';
export const AI_REVIEW_DEFERRED = 'AI_REVIEW_DEFERRED';
// the final outcome after CONTINUATION_TIMEOUT_LIMIT real review timeouts of the same proposal: a technical failure,
// not a refusal (no retire of old content). Not retryable: see d10-enrichment-residue-policy.ts.
export const AI_REVIEW_TIMEOUT = 'AI_REVIEW_TIMEOUT';
// C-1207-18: 'short_timeout' = a timeout inside a window shorter than COUNTED_TIMEOUT_MIN_WINDOW_MS (the short window of an
// ordinary call): not a real timeout of the proposal, it is not counted towards the limit of two (the long continuation
// step reviews it with the real window)
// C-1217-14: 'slot' = both places for high reviews of the project were taken; nothing was paid, no attempt is counted
export type DeferCause = 'slot' | 'budget' | 'timeout' | 'short_timeout' | 'error' | 'claimed';
export const COUNTED_TIMEOUT_MIN_WINDOW_MS = 45000;

function parsedContext(input: { context: unknown }): any {
  try { return typeof input.context === 'string' ? JSON.parse(input.context) : input.context ?? null; } catch { return null; }
}
const asksTranslation = (missing: unknown) => Array.isArray(missing) &&
  (missing.includes('translation_ua') || missing.includes('translation_en'));

/** The risky group of an expression review input, or null (ordinary: effort low). */
export function expressionReviewRisk(input: { context: unknown; missing: unknown; answer?: any }): ReviewRisk | null {
  if (!asksTranslation(input.missing)) return null;
  if (input.answer?.kept_translation === true) return 'kept_recheck';
  const c = parsedContext(input);
  if (c?.no_definition === true || c?.unconfirmed_unit === true) return 'no_definition';
  if (c?.sense_choice_required === true || (Array.isArray(c?.senses) && c.senses.length >= 2)) return 'multi_sense';
  return null;
}

export function deferredDecision(cause: DeferCause, detail = ''): string {
  return `${AI_REVIEW_DEFERRED}: ${cause}${detail ? ` - ${detail}` : ''} (temporarily unavailable, the item is not written)`;
}
/** The cause of a deferred decision, or null for a real verdict (null = accepted, other strings = refusals). */
export function reviewDeferral(decision: string | null | undefined): DeferCause | null {
  if (typeof decision !== 'string' || !decision.startsWith(`${AI_REVIEW_DEFERRED}: `)) return null;
  const cause = decision.slice(AI_REVIEW_DEFERRED.length + 2).split(/[\s-]/, 1)[0];
  return (['slot', 'budget', 'timeout', 'short_timeout', 'error', 'claimed'] as const).find(x => x === cause) ?? 'error';
}

/** Whether a high review may start now, and its abort time: never past the outer call's deadline (minus the write
 * margin), never longer than RISK_REVIEW_MAX_MS. No deadline (a call outside the batch path): RISK_REVIEW_MAX_MS. */
export function riskReviewWindow(deadlineAt: number | undefined, now: number): { start: boolean; timeoutMs: number } {
  const max = currentRiskWindowMaxMs() ?? RISK_REVIEW_MAX_MS;
  if (deadlineAt === undefined) return { start: true, timeoutMs: max };
  const left = deadlineAt - now - REVIEW_WRITE_MARGIN_MS;
  if (left < RISK_REVIEW_MIN_START_MS - REVIEW_WRITE_MARGIN_MS) return { start: false, timeoutMs: 0 };
  return { start: true, timeoutMs: Math.min(max, left) };
}

// C-1207-18: the long continuation step of a request (body.continuation_window_ms) reviews with a window up to this many
// ms; the value is request scoped (parallel requests never mix), outside such a request the window is RISK_REVIEW_MAX_MS
const riskWindowScope = new AsyncLocalStorage<{ maxMs: number }>();
export const CONTINUATION_CALL_BUDGET_MS = 70000;   // preparation <= 5 s + window 60 s + write margin 4 s, with air
export function withRiskWindow<T>(maxMs: number, fn: () => Promise<T>): Promise<T> { return riskWindowScope.run({ maxMs }, fn); }
export function currentRiskWindowMaxMs(): number | undefined { return riskWindowScope.getStore()?.maxMs; }

/** Runs the tasks with at most `limit` at a time; every task settles on its own (one failure never drops another). */
export async function runLimited<T>(tasks: Array<() => Promise<T>>, limit: number): Promise<PromiseSettledResult<T>[]> {
  const out: PromiseSettledResult<T>[] = new Array(tasks.length);
  let next = 0;
  const worker = async () => {
    while (next < tasks.length) {
      const i = next++;
      try { out[i] = { status: 'fulfilled', value: await tasks[i]() }; }
      catch (reason) { out[i] = { status: 'rejected', reason }; }
    }
  };
  await Promise.all(Array.from({ length: Math.max(1, Math.min(limit, tasks.length)) }, worker));
  return out;
}

// C-1207-10 (decided 08.12.2026, query 1051: the same ha godt av input - with the kept marks high accepted the wrong
// second pair 3/3, without them it dropped it 3/3): when a translation is requested the reviewer gets no marks of
// origin or earlier approval - an old translation is judged like any proposal. The basis, the selected senses, the
// requested fields and the equivalents stay; the marks stay for the code (risk group, card translation, sense checks).
// C-1207-16: ignored_sense_refs (a reference the code dropped, see normalizeSenseAnswer) is a mark of processing too
export const ORIGIN_MARKS = ['kept_translation', 'kept_example', 'duplicate_content_origin', 'ignored_sense_refs'] as const;
export function reviewInputForModel<T extends { missing: unknown; answer?: any }>(input: T): T {
  if (!asksTranslation(input.missing) || !input.answer || typeof input.answer !== 'object') return input;
  const answer = { ...input.answer };
  for (const k of ORIGIN_MARKS) delete answer[k];
  return { ...input, answer };
}

/** An abort of the review call by its own time limit (fetch AbortSignal.timeout). */
export function isReviewTimeout(e: unknown): boolean {
  const name = (e as any)?.name, text = String((e as any)?.message ?? e);
  return name === 'TimeoutError' || name === 'AbortError' || /signal (has been )?(timed out|aborted)|timed out/i.test(text);
}
