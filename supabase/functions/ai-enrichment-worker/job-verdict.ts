// supabase/functions/ai-enrichment-worker/job-verdict.ts
// C-1215-02 (M314, package A, 15.12.2026): what one analysis job already decided about a card is used again by the later
// calls of the same job - for words and expressions, one language or the pair, an old or a new translation.
//  1. A translation published in this job is not reviewed again. M310 marked only one case (an expression, one requested
//     language): an expression with uk + en and every word were reviewed again after a retry, a second verdict could refuse
//     what the first one had approved and published.
//  2. A refused old example is not reviewed again for the same basis, card translation and sentences.
//  3. A failure of the model or of the connection is never a verdict: the item waits for the next attempt (at most three,
//     counted by d10_record_enrichment_outcome_v1), it is never generated anew because of it.

/** written into enrichment_evidence.job_publication by the publication itself (the same transaction as the row) */
export type JobPublication = { job_id: string; path: 'g7' | 'generation'; continuation_id: string | null;
  basis_sha: string; basis_missing: string[] };

export function jobPublicationOf(c: { jobId?: string | null; basisSha?: string | null; basisMissing?: string[];
  g7KeepingNow?: boolean; publishContinuation?: { id: string } | null }): JobPublication | null {
  if (!c.jobId || !c.basisSha) return null;   // no job or no fingerprint of the basis: nothing can be proven later
  return { job_id: c.jobId, path: c.g7KeepingNow ? 'g7' : 'generation', continuation_id: c.publishContinuation?.id ?? null,
    basis_sha: c.basisSha, basis_missing: [...(c.basisMissing ?? [])] };
}
export function withJobPublication<T extends Record<string, any>>(row: T, mark: JobPublication | null): T {
  return mark ? { ...row, enrichment_evidence: { ...(row.enrichment_evidence ?? {}), job_publication: mark } } : row;
}

const text = (v: unknown) => String(v ?? '').trim();
const first = (v: unknown) => Array.isArray(v) ? text(v[0]) : '';

/**
 * The row was published in THIS job and is still what the card shows, next to the same translation of the other language
 * its review saw. The caller proves the two other conditions: the content is bound to its accepted review of the current
 * rules (hasCurrentAiEvidence / currentExpressionEvidence) and the basis fingerprint is unchanged (basisUnchanged).
 */
export function publishedInJob(row: any, jobId: string, displayed: readonly any[]): boolean {
  const mark = row?.enrichment_evidence?.job_publication as JobPublication | undefined;
  if (row?.source !== 'ai_fallback' || Number(row?.translation_rank) !== 1 || mark?.job_id !== jobId || !mark.basis_sha ||
      !Array.isArray(mark.basis_missing)) return false;
  const uk = row.language_code === 'uk';
  const shown = (lang: string) => displayed.find((t) => t?.language_code === lang);
  const own = shown(row.language_code), partner = shown(uk ? 'en' : 'uk');
  // a catalog expression without a card has no translation id in its fallback basis: source + text identify the row
  if (!own || text(own.value) !== text(row.translation) ||
      (own.translation_id != null ? own.translation_id !== row.id : own.source !== 'ai_fallback')) return false;
  const proposal = row.enrichment_evidence?.review?.approved_proposal;
  const reviewedPartner = first(proposal?.answer?.[uk ? 'translation_en' : 'translation_ua']) ||
    text(proposal?.context?.[uk ? 'kept_english_translation' : 'kept_ukrainian_translation']);
  // C-1216-05: an English the review found to be of another sense is not shown any more - that is its own consequence
  if (!partner && row.enrichment_evidence?.review?.retained_language_conflict) return true;
  return reviewedPartner ? text(partner?.value) === reviewedPartner : !partner;
}

/** the identity of a verdict about an OLD example: the sentences with their highlights, for this card translation */
export function exampleVerdictOf(translationUk: unknown, example: any): { context: Record<string, unknown>; proposal: Record<string, unknown> } | null {
  const uk = Array.isArray(translationUk) ? first(translationUk) : text(translationUk);
  if (!uk || !text(example?.example_nb) || !text(example?.example_translation_ua)) return null;
  return { context: { example_verdict: 'v1', card_translation: uk },
    proposal: { example_nb: text(example.example_nb), example_translation_ua: text(example.example_translation_ua),
      example_highlights_nb: (example.example_highlights_nb ?? []).map(String),
      example_highlights_uk: (example.example_highlights_uk ?? []).map(String) } };
}

/** a failure of the transport, the platform or an unusable answer of the model; everything else keeps its own error */
export function technicalAiFailure(error: unknown): boolean {
  const name = error instanceof Error ? error.name : '';
  if (name === 'TypeError' || name === 'AbortError' || name === 'TimeoutError' || name === 'SyntaxError') return true;
  const message = error instanceof Error ? error.message : String(error ?? '');
  return /HTTP[_ ](?:408|409|425|429|5\d\d)\b/i.test(message) ||
    /AI_REVIEW_(?:INCOMPLETE|JSON_INVALID|SCHEMA_INVALID)|_OPENAI_INCOMPLETE|timed? ?out|connection (?:reset|refused|closed)|error sending request|fetch failed|network error/i.test(message);
}
