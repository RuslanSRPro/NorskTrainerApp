// C-1204-02 (agreed 04.12.2026): a failure of the whole infrastructure (database or worker timeouts, 5xx,
// lost connection, rate limit) must not burn the attempts of a job step and must not make the job skip work.
// The step waits with a growing pause and goes on when the infrastructure answers again. Only after
// INFRA_WAIT_LIMIT_MS of waiting does the caller give up on the step and list what was not done per item.
// Pure functions, shared by pipeline-supervisor and its tests.

export const INFRA_WAIT_UNTIL_KEY = '__d10_infra_wait_until_ms_v1__';
export const INFRA_WAIT_SINCE_KEY = '__d10_infra_wait_since_ms_v1__';
export const INFRA_WAIT_STEP_KEY = '__d10_infra_wait_step_v1__';
export const INFRA_WAIT_LIMIT_MS = 6 * 60 * 60 * 1000;
export const INFRA_WAIT_DELAYS_MS = [60_000, 120_000, 300_000, 600_000, 900_000];

const INFRA_STATUSES = new Set([0, 429, 500, 502, 503, 504, 520, 522, 524, 546]);
const INFRA_TEXT = /timeout|timed out|time out|connection|terminated|econnreset|unavailable|wallclock|worker_resource_limit|earlydrop|resource_exhausted|high demand|canceling statement|too many clients|remaining connection slots/i;

export type InfraCheckInput = { network_error?: string | null; status?: number | null; data?: unknown };

export function isInfraText(text: string | null | undefined): boolean {
  return typeof text === 'string' && INFRA_TEXT.test(text);
}

export function isInfraFailure(result: InfraCheckInput | null | undefined): boolean {
  if (!result) return false;
  if (result.network_error) return true;
  if (typeof result.status === 'number' && INFRA_STATUSES.has(result.status)) return true;
  let text = '';
  try { text = JSON.stringify(result.data ?? ''); } catch { text = String(result.data ?? ''); }
  if (/"source_deferred"\s*:\s*true/.test(text)) return false; // a source quota has its own wait
  if (/"status"\s*:\s*(5\d\d|429)/.test(text)) return true;
  return isInfraText(text);
}

export type InfraWaitPlan =
  | { kind: 'wait'; untilMs: number; sinceMs: number; step: number; delayMs: number }
  | { kind: 'limit_reached'; sinceMs: number; waitedMs: number };

// offsets are only read; the caller writes the plan into its state.
export function planInfraWait(offsets: Record<string, number>, nowMs: number,
  limitMs = INFRA_WAIT_LIMIT_MS): InfraWaitPlan {
  const since = Number.isFinite(offsets[INFRA_WAIT_SINCE_KEY]) ? offsets[INFRA_WAIT_SINCE_KEY] : nowMs;
  const waited = nowMs - since;
  if (waited >= limitMs) return { kind: 'limit_reached', sinceMs: since, waitedMs: waited };
  const step = Number.isFinite(offsets[INFRA_WAIT_STEP_KEY]) ? offsets[INFRA_WAIT_STEP_KEY] : 0;
  const delay = INFRA_WAIT_DELAYS_MS[Math.min(step, INFRA_WAIT_DELAYS_MS.length - 1)];
  const until = Math.min(nowMs + delay, since + limitMs);
  return { kind: 'wait', untilMs: until, sinceMs: since, step: step + 1, delayMs: until - nowMs };
}

export function clearInfraWait(offsets: Record<string, number>): boolean {
  const had = INFRA_WAIT_SINCE_KEY in offsets || INFRA_WAIT_UNTIL_KEY in offsets || INFRA_WAIT_STEP_KEY in offsets;
  delete offsets[INFRA_WAIT_SINCE_KEY];
  delete offsets[INFRA_WAIT_UNTIL_KEY];
  delete offsets[INFRA_WAIT_STEP_KEY];
  return had;
}
