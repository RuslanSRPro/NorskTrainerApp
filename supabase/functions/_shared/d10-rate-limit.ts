// D10 12.11.2026 (agreed, tempo item 1): Supabase limits Edge Function ->
// Edge Function calls (30 per call chain per 60 s, changelog 43644). Above the
// budget fetch() throws RateLimitError { retryAfterMs }. Our functions caught it
// as an unhandled exception and answered 500 in ~16 ms; the item then waited
// 30 s and failed again in the same window (job ceb88be2: 31 such answers,
// ~11 min of NAOB idle). Now the wait time travels up as 429 + retry_after.

const DEFAULT_RATE_LIMIT_SECONDS = 60;

export function rateLimitRetrySeconds(err: unknown): number | null {
  if (!err || typeof err !== 'object') return null;
  const e = err as { name?: unknown; retryAfterMs?: unknown; message?: unknown };
  const ms = Number(e.retryAfterMs);
  const named = e.name === 'RateLimitError' ||
    /rate limit exceeded for trace/i.test(String(e.message ?? ''));
  if (!named && !Number.isFinite(ms)) return null;
  if (Number.isFinite(ms) && ms > 0) return Math.max(1, Math.ceil(ms / 1000));
  return DEFAULT_RATE_LIMIT_SECONDS;
}

export function rateLimitResponse(
  seconds: number,
  body: Record<string, unknown>,
  headers: Record<string, string>,
): Response {
  return Response.json(
    { ok: false, stage: 'rate_limited', error: 'EDGE_FUNCTION_RATE_LIMITED',
      retry_after_seconds: seconds, ...body },
    { status: 429, headers: { ...headers, 'Retry-After': String(seconds) } },
  );
}
