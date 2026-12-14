// The AI review outcome kept in the enrichment journal evidence (result_evidence.ai_review).
// C-1206-07 (06.12.2026): kept also without a sense diagnostic when the answer carries an AI review code or the
// generation requests really sent (generation_requests, recorded by ai-enrichment-worker, generation-request.ts) -
// before, a refusal without a sense diagnostic (fare feil 22.11) kept nothing here.
export function aiReviewOutcome(detail: unknown): Record<string, unknown> {
  let value: any = detail;
  for (let depth = 0; depth < 6; depth++) {
    if (typeof value === 'string') { try { value = JSON.parse(value); } catch { return {}; } continue; }
    if (Array.isArray(value)) { value = value[0]; continue; }
    if (!value || typeof value !== 'object') return {};
    const found = value.sense_diagnostic ?? value.review?.sense_diagnostic;
    const diagnostic = found && typeof found === 'object' ? found : null;
    const requests = Array.isArray(value.generation_requests) && value.generation_requests.length
      ? value.generation_requests : null;
    const code = typeof value.error === 'string' && /^AI_[A-Z0-9_]+/.test(value.error) ? value.error : null;
    if (!diagnostic && !requests && !code) return {};
    return { ai_review: { error: value.error ?? value.reason ?? null,
      review_reason: value.review_reason ?? value.reason ?? null,
      sense_diagnostic: diagnostic, refusal: diagnostic?.refusal ?? null,
      ...(value.review_checks !== undefined ? { review_checks: value.review_checks } : {}),
      ...(requests ? { generation_requests: requests } : {}) } };
  }
  return {};
}

// C-1206-07: the journal keeps 2000 characters of an error text; a longer text is cut HERE with an explicit mark
// (characters kept / total), never silently by the database.
export const ERROR_TEXT_MAX_CHARS = 2000;
export function boundedErrorText(text: string, max = ERROR_TEXT_MAX_CHARS): string {
  if (text.length <= max) return text;
  const mark = ` …[truncated: ${text.length} chars]`;
  return text.slice(0, Math.max(0, max - mark.length)) + mark;
}

// C-1206-07: the generation requests are evidence (jsonb), not error text: removed from the text copy only
export function withoutGenerationRequests(detail: unknown, depth = 0): unknown {
  if (depth > 6) return detail;
  if (Array.isArray(detail)) return detail.map((x) => withoutGenerationRequests(x, depth + 1));
  if (typeof detail === 'string') {
    if (!detail.includes('generation_requests')) return detail;
    try { return JSON.stringify(withoutGenerationRequests(JSON.parse(detail), depth + 1)); } catch { return detail; }
  }
  if (detail && typeof detail === 'object') {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(detail as Record<string, unknown>)) {
      if (k !== 'generation_requests') out[k] = withoutGenerationRequests(v, depth + 1);
    }
    return out;
  }
  return detail;
}

// Only use a reason attached to this item. Batch errors can describe another card.
export function enrichmentFailure(stage: string, status: string, code: string, itemDetail: unknown) {
  const items = Array.isArray(itemDetail) ? itemDetail : [itemDetail];
  const reasons = items.flatMap(item => {
    if (typeof item === 'string') {
      try { item = JSON.parse(item); } catch { return [item]; }
    }
    const reason = item?.review_reason ?? item?.refusal?.reason ?? item?.reason ?? item?.message ?? item?.error;
    return typeof reason === 'string' ? [reason] : [];
  }).map((reason: string) => reason.trim()).filter(Boolean);
  return { stage, status, code, reason: boundedErrorText([...new Set(reasons)].join(' | ') || code, 500) };
}
