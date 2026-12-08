// supabase/functions/ai-enrichment-worker/ai-usage.ts
// C-1207-09 (decided 08.12.2026): the cost of AI calls of one ai-enrichment-worker request. Every model call (generation
// and review, Gemini and OpenAI, words and expressions) adds one row - stage, provider, model, effort, risk group,
// items, time, outcome, tokens - to the request's own list (AsyncLocalStorage: no global state, parallel requests never
// mix); the request handler writes the list once at its end (d10_record_ai_usage_v1). Nothing is recorded outside a
// request scope (tests, the review experiment) or in a dry / diagnostic run. Tokens are normalised: output includes
// reasoning / thinking tokens for both providers (both bill them as output); cached is part of input.
import { AsyncLocalStorage } from 'node:async_hooks';
export type AiUsageRow = { stage: string; provider: 'openai' | 'gemini'; model: string; effort: string | null;
  risk_group: string | null; items: number | null; ms: number; outcome: 'ok' | 'http_error' | 'timeout' | 'error';
  input_tokens: number | null; cached_tokens: number | null; output_tokens: number | null; reasoning_tokens: number | null };
export type AiUsageScope = { rows: AiUsageRow[]; jobId: string | null; record: boolean };
const scope = new AsyncLocalStorage<AiUsageScope>();
export const newAiUsageScope = (): AiUsageScope => ({ rows: [], jobId: null, record: false });
export function withAiUsage<T>(s: AiUsageScope, fn: () => Promise<T>): Promise<T> { return scope.run(s, fn); }
export function currentAiUsage(): AiUsageScope | undefined { return scope.getStore(); }
const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) ? v : null);
export function openaiTokens(u: any) {
  return { input_tokens: num(u?.input_tokens), cached_tokens: num(u?.input_tokens_details?.cached_tokens),
    output_tokens: num(u?.output_tokens), reasoning_tokens: num(u?.output_tokens_details?.reasoning_tokens) };
}
export function geminiTokens(m: any) {
  const out = num(m?.candidatesTokenCount), thoughts = num(m?.thoughtsTokenCount);
  return { input_tokens: num(m?.promptTokenCount), cached_tokens: num(m?.cachedContentTokenCount),
    output_tokens: out === null && thoughts === null ? null : (out ?? 0) + (thoughts ?? 0), reasoning_tokens: thoughts };
}
const NO_TOKENS = { input_tokens: null, cached_tokens: null, output_tokens: null, reasoning_tokens: null };
export type UsageMeta = { stage: string; items?: number | null; risk_group?: string | null };
/** One finished call. `answer` = the provider's response body (null when the call failed before it). */
export function recordAiUsage(meta: UsageMeta & { provider: 'openai' | 'gemini'; model: string; effort?: string | null },
  started: number, outcome: AiUsageRow['outcome'], answer: any = null): void {
  const s = scope.getStore();
  if (!s) return;
  const tokens = answer == null ? NO_TOKENS : meta.provider === 'openai' ? openaiTokens(answer.usage) : geminiTokens(answer.usageMetadata);
  s.rows.push({ stage: meta.stage, provider: meta.provider, model: meta.model, effort: meta.effort ?? null,
    risk_group: meta.risk_group ?? null, items: meta.items ?? null, ms: Date.now() - started, outcome, ...tokens });
}
export const failureOutcome = (e: unknown): AiUsageRow['outcome'] => {
  const name = (e as any)?.name, text = String((e as any)?.message ?? e);
  return name === 'TimeoutError' || name === 'AbortError' || /timed out|signal (has been )?aborted/i.test(text) ? 'timeout'
    : /HTTP_?\s?\d{3}/i.test(text) ? 'http_error' : 'error';
};
