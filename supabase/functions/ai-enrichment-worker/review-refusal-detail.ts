// Keep diagnostics when equivalents are saved but the example still fails.
export function reviewRefusalDetail(review: any): Record<string, unknown> {
  if (!review) return {};
  const answer = review.approved_proposal?.answer;
  return { review_reason: String(review.reason ?? '').slice(0,500), review_checks: review.checks ?? null,
    example_target: review.example_target ?? null,
    proposed: { uk: answer?.translation_ua ?? null, en: answer?.translation_en ?? null,
      example_nb: answer?.example_nb ?? null } };
}
