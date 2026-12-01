export function aiReviewOutcome(detail: unknown): Record<string, unknown> {
  let value: any = detail;
  for (let depth = 0; depth < 6; depth++) {
    if (typeof value === 'string') { try { value = JSON.parse(value); } catch { return {}; } continue; }
    if (Array.isArray(value)) { value = value[0]; continue; }
    if (!value || typeof value !== 'object') return {};
    const diagnostic = value.sense_diagnostic ?? value.review?.sense_diagnostic;
    if (!diagnostic || typeof diagnostic !== 'object') return {};
    return { ai_review: { error: value.error ?? value.reason ?? null,
      review_reason: value.review_reason ?? value.reason ?? null,
      sense_diagnostic: diagnostic, refusal: diagnostic.refusal ?? null } };
  }
  return {};
}
