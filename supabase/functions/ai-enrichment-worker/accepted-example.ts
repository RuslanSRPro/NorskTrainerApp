// A reviewed pair is fixed while the translation is corrected. Final joint review checks sense agreement.
export function acceptedExampleFields(answer: any) {
  if (typeof answer?.example_nb !== 'string' || !answer.example_nb.trim() ||
      typeof answer?.example_translation_ua !== 'string' || !answer.example_translation_ua.trim()) {
    throw new Error('ACCEPTED_EXAMPLE_PAIR_REQUIRED');
  }
  return { example_nb: answer.example_nb, example_translation_ua: answer.example_translation_ua,
    example_highlights_nb: answer.example_highlights_nb, example_highlights_uk: answer.example_highlights_uk };
}
export function withAcceptedExample(answer: any, pair: ReturnType<typeof acceptedExampleFields>) {
  if (!answer || typeof answer !== 'object') return answer;
  return { ...answer, ...pair };
}

// A subset approval cannot overrule a later joint rejection of that same pair.
// A highlight-only defect does not invalidate the sentences.
export function examplePairRejected(reason: unknown, review: any): boolean {
  const c = review?.checks;
  return reason === 'AI_EXAMPLE_REVIEW_REJECTED' || Boolean(review?.example_target?.reason) ||
    ['example_sense','example_translation','target_realized','form_supported'].some(k => c?.[k] === false);
}
export function releaseRejectedExample<T extends { acceptedExample?: unknown; candidate: { qualityDiagnostic?: unknown } }>(
  pending: T, reason: unknown,
): boolean {
  if (!pending.acceptedExample || !examplePairRejected(reason, pending.candidate.qualityDiagnostic)) return false;
  pending.acceptedExample = undefined;
  return true;
}
export function claimReleasedExampleRetry(pending: {acceptedExampleReleaseRetried?:boolean}, attempt:number, released:boolean):boolean {
  if(!released||attempt===0||pending.acceptedExampleReleaseRetried)return false;
  pending.acceptedExampleReleaseRetried=true;
  return true;
}
