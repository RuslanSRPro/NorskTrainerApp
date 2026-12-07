// D10 25.10.2026 (agreed, point 4): ONE list of the reasons that are a
// decision about a single word, not a failure of the job. A word with such a
// reason is shown "for review" (it does not become a learning card); the rest
// of the job finishes normally. Any reason NOT in these lists still blocks
// the job (needs_manual_review), so a real error is never hidden.
// Used by: job-enrichment-batch-worker, ai-enrichment-worker,
// completion-contract runtime, pipeline-supervisor, get-job-status.

// Admission gate: the word could not be admitted automatically.
export const GATE_REVIEW_CODES: ReadonlySet<string> = new Set([
  'AMBIGUOUS_POS_WITHOUT_ARTICLE',      // part of speech unclear, no own article
  'CONFIRMED_ORDBOKENE_POS_CONFLICT',   // the dictionary confirms another part of speech
  'CONFIRMED_ARTICLE_POS_CONFLICT',
  'NO_CONFIRMED_WHOLE_UNIT_REGISTRATION', // not found as a whole word / expression
  'unknown_pos_requires_review',
  // D10 10.11.2026 (D10_job_problems_v1): a family expression the dictionaries did not verify stays a grey
  // candidate - a decision about that expression, not a failure of the job (gå / ta jobs ended "needs review").
  'FAMILY_EXPRESSION_NOT_VERIFIED',
  // C-1206-03 (decided 06.12.2026): a source did not answer after its attempts - not a decision about the unit (never
  // "not in the source") and not a failure of the job: the job completes, the unit is listed per word (problem list,
  // «Проблемні слова» → «Джерело не відповіло», re-run from there).
  'SOURCE_CHECK_INCOMPLETE',
  // C-1206-07 (decided 06.12.2026): a source-confirmed expression item that has no catalog row after the binding step
  // cannot take the expression route; it is listed per word (expression_route_missing) instead of being promoted as a
  // word card past every chain - the other items of the job go on.
  'EXPRESSION_ROUTE_MISSING',
]);

// Enrichment: the card exists but a step cannot fill it. The first five are
// the codes job-enrichment-batch-worker already treated as "for review"
// (15.10 / 17.10.2026); the last two are added on 25.10.2026.
export const ENRICHMENT_REVIEW_CODES: readonly string[] = [
  'AI_POS_SENSE_REVIEW_REJECTED',
  'AI_EXISTING_LANGUAGE_SENSE_MISMATCH', // retained language belongs to another sense; decision about one card
  'AI_SINGLE_TRANSLATION_REQUIRED',
  // C-1130 T-3 (30.11.2026): the AI returned no translation (was reported under AI_SINGLE_TRANSLATION_REQUIRED) -
  // still a decision about one card, never a failure of the job
  'AI_NO_TRANSLATION_RETURNED',
  'AI_REQUESTED_EXAMPLE_MISSING',
  'AI_SOURCE_PERIOD_CHANGED_TO_NEW_MOON',
  'pos_mismatch_filtered',
  'SELECTED_BM_ARTICLE_REQUIRED',         // no unique article of the POS for AI
  'SELECTED_ARTICLE_DEFINITION_MISSING',  // the article has no explanation
  // D10 10.11.2026 (D10_job_problems_v1): the AI example was generated twice and both times its highlighted
  // words did not match the sentence - a decision about one word (no example), not a failure of the job.
  'AI_EXAMPLE_HIGHLIGHTS_INVALID',
  // D10 11.11.2026 (agreed after 442): an expression no dictionary confirmed as a whole unit and without an own
  // explanation is not translated by AI (rule of 09.11) - a decision about that expression, not a job failure.
  'AI_EXPRESSION_OWN_DEFINITION_REQUIRED',
  // C-1123-12 (23.11.2026, query 665: kjenne noun, and an expression in the bli jobs of 23.11 morning): the AI review
  // decisions that ai-enrichment-worker already retried once in the same call (REVIEW_RETRY_REASONS) were not in this
  // list, so the batch worker counted them as a permanent error -> "1 enrichment items failed". They are a decision
  // about one card (the word is marked for review, the translation of an example-only rejection is kept), not a
  // failure of the job - recorded as no data / ai_review_rejected like the codes above.
  'AI_EXAMPLE_REVIEW_REJECTED',
  'AI_SENSE_AMBIGUOUS',
  'AI_SENSE_REF_UNKNOWN',
  'AI_MAIN_SENSE_UNDETERMINED',
  // C-1201-05: the meaning of an expression of the article given as the word's meaning (code check) - a decision
  // about one card, never a failure of the job
  'AI_EXPRESSION_MEANING_AS_WORD',
  // C-1206-07: the review answer was not ONE verdict about this item (no verdict, two verdicts, another lemma / part of
  // speech, no reason) - a protocol error of the model answer, listed per card after its single retry; never a job
  // failure, never evidence of a bad translation (retire-policy.ts does not count it as a review verdict)
  'AI_REVIEW_PROTOCOL_ERROR',
];

export const ENRICHMENT_REVIEW_PATTERN = new RegExp(ENRICHMENT_REVIEW_CODES.join('|'));

// AI context codes: the word gets the "for review" mark of 15.10.2026.
export const AI_CONTEXT_REVIEW_CODES: readonly string[] = [
  'SELECTED_BM_ARTICLE_REQUIRED',
  'SELECTED_ARTICLE_DEFINITION_MISSING',
];

export function aiContextReviewCode(message: string): string | null {
  const text = String(message ?? '');
  return AI_CONTEXT_REVIEW_CODES.find((code) => text.startsWith(code)) ?? null;
}

type GateItem = {
  status?: unknown;
  current_stage?: unknown;
  admission_reason?: unknown;
  admission_status?: unknown;
  promotion_status?: unknown;
};

// A function word rejected by design (same rule as the completion snapshot).
export function isFunctionWordItem(item: GateItem): boolean {
  return item?.current_stage === 'admission_gate' &&
    item?.admission_status === 'rejected' &&
    typeof item?.admission_reason === 'string' && item.admission_reason.startsWith('function_word_');
}

// A word stopped at the admission gate with a review reason.
export function isGateReviewItem(item: GateItem): boolean {
  return item?.status === 'done' &&
    item?.current_stage === 'admission_gate' &&
    item?.promotion_status === 'not_promoted' &&
    typeof item?.admission_reason === 'string' &&
    GATE_REVIEW_CODES.has(item.admission_reason);
}

// D10 27.10.2026 (agreed): a closed "surface as lemma" probe
// (_shared/d10-surface-probe.ts). Like a function word it is rejected by
// design: neither "for review" nor a blocker. Same rule as the completion
// snapshot v2 (admission_reason surface_probe_*, rule_type surface_probe).
export function isSurfaceProbeItem(item: GateItem): boolean {
  return item?.status === 'done' &&
    item?.current_stage === 'admission_gate' &&
    item?.promotion_status === 'not_promoted' &&
    item?.admission_status === 'rejected' &&
    typeof item?.admission_reason === 'string' &&
    item.admission_reason.startsWith('surface_probe_');
}
