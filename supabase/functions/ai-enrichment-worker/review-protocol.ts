// C-1206-07 (decided 06.12.2026): an answer of the review model that cannot be read as ONE verdict about THIS item is a
// protocol error of the model answer, not a semantic refusal: no verdict, two or more verdicts for one item, a verdict
// that names another lemma (or, for words, another part of speech), a verdict without a reason string. It is never
// evidence of a bad translation: it gets its own code AI_REVIEW_PROTOCOL_ERROR with the exact detail, the same single
// retry as the other review outcomes (no extra cycle), then a clear problem «Проблемні слова» → ai_review_protocol_error.
// It never retires or downgrades existing content (retire-policy.ts). Before: all of these were AI_POS_SENSE_REVIEW_REJECTED
// with the model reason (often empty) - fare feil 22.11.2026: every flag true, reason empty, refused.
export const AI_REVIEW_PROTOCOL_ERROR = 'AI_REVIEW_PROTOCOL_ERROR';

export function reviewProtocolError(matches: readonly any[], input: { lemma: string; pos?: string | null },
  options: { checkPos?: boolean } = {}): string | null {
  if (matches.length === 0) return 'verdict_missing: the review returned no verdict for this item';
  if (matches.length > 1) return `verdict_duplicate: the review returned ${matches.length} verdicts for one item`;
  const v = matches[0];
  if (v?.lemma !== input.lemma) {
    return `verdict_lemma_mismatch: expected "${input.lemma}", the verdict names "${String(v?.lemma ?? '')}"`;
  }
  if (options.checkPos && v?.pos !== input.pos) {
    return `verdict_pos_mismatch: expected "${String(input.pos ?? '')}", the verdict names "${String(v?.pos ?? '')}"`;
  }
  // C-1217-08 (rangle, 17.12.2026: «дзвеніти» refused with «The Norwegian example is missing» - no example was asked - and no pair
  // judged; a worse word replaced it): the pair list decides the translations. A list that does not judge the asked pairs, with no
  // failed criterion named beside it, says nothing about the translation.
  const pairs = v?.translation_pairs_result;
  if (pairs?.error && pairs.named_fault !== true) {
    return `verdict_pairs_incomplete: ${pairs.error}`;
  }
  // C-1218-09: a link of the example check without an answer
  if (v?.example_check_error) return `verdict_example_check_incomplete: ${v.example_check_error}`;
  if (typeof v?.reason !== 'string') return 'verdict_reason_missing: the verdict has no reason field';
  return null;
}

// The reason line of a protocol refusal (problem list detail, journal review_reason)
export function protocolReason(detail: string): string {
  return `${AI_REVIEW_PROTOCOL_ERROR}: ${detail}`;
}
