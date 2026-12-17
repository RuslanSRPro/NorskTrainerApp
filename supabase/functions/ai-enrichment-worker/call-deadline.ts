// supabase/functions/ai-enrichment-worker/call-deadline.ts
// C-1217-14 (the user's acceptance list, 17.12.2026): no model call starts when the time left in the outer call is not enough
// for it. Until now only the high reviews looked at the deadline; generation, the low reviews, the highlight repair and the
// example-only review started at any moment, the batch worker stopped waiting at 40 s and the paid answer was lost.
// The check sits in the lowest layer (every fetch to a model), so a new caller cannot forget it. The deadline is scoped to the
// request. Outside such a scope (a single manual call, the experiment) nothing changes. A started call keeps its own time
// limit: its verdict is saved by the handler even when the batch worker has stopped waiting, and the next attempt uses it.
import { AsyncLocalStorage } from 'node:async_hooks';
import { deferredDecision } from './review-risk.ts';

// measured 13-17.12.2026 (private.d10_ai_usage_v1): OpenAI low p97 7.6 s (213 calls), Gemini p97 2.4 s (185 calls)
export const OPENAI_MIN_START_MS = 10000;
export const GEMINI_MIN_START_MS = 5000;
const scope = new AsyncLocalStorage<{ deadlineAt: number }>();
export const withCallDeadline = <T>(deadlineAt: number, fn: () => Promise<T>): Promise<T> => scope.run({ deadlineAt }, fn);
export function requireCallTime(minMs: number, stage: string): void {
  const s = scope.getStore();
  if (s && s.deadlineAt - Date.now() < minMs) throw new Error(deferredDecision('budget', `${stage} was not started, too little time left in this call`));
}
/** the call was not started for lack of time: nothing was paid */
export const isBudgetStop = (e: unknown): boolean => String((e as any)?.message ?? e).startsWith('AI_REVIEW_DEFERRED: budget');
/** the decision for an item whose model call failed: not started = a free wait, anything else = a counted attempt */
export const failureDeferral = (e: unknown, detail: string): string => deferredDecision(isBudgetStop(e) ? 'budget' : 'error', detail);
