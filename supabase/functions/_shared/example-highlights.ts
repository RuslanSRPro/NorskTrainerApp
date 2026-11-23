export type HighlightRange = { start: number; end: number };
export function fragmentRanges(text: string, fragments: unknown): HighlightRange[] | null {
  if (!Array.isArray(fragments) || fragments.length > 16) return null;
  const ranges: HighlightRange[] = [];
  for (const fragment of new Set(fragments)) {
    if (typeof fragment !== 'string' || !fragment.trim() || fragment !== fragment.trim()) return null;
    const occurrences: HighlightRange[] = [];
    let at = 0;
    while (at <= text.length) {
      const start = text.indexOf(fragment, at);
      if (start < 0) break;
      const end = start + fragment.length;
      if (!/\p{L}|\p{N}/u.test(text[start - 1] ?? '') && !/\p{L}|\p{N}/u.test(text[end] ?? '')) occurrences.push({start,end});
      at = start + 1;
    }
    // Repetition is explicit only if every occurrence is requested. Never guess one of several.
    if (!occurrences.length || occurrences.length !== fragments.filter(x => x === fragment).length) return null;
    ranges.push(...occurrences);
  }
  ranges.sort((a, b) => a.start - b.start);
  if (ranges.some((r, i) => i > 0 && r.start < ranges[i - 1].end)) return null;
  return ranges;
}
export function proposalHighlights(answer: any) {
  const nb = String(answer?.example_nb ?? '').trim();
  const uk = String(answer?.example_translation_ua ?? '').trim();
  const nbRanges = fragmentRanges(nb, answer?.example_highlights_nb);
  const ukRanges = fragmentRanges(uk, answer?.example_highlights_uk);
  // A natural Ukrainian sentence may omit a copula (Hun er hjemme -> Вона вдома).
  // An empty, explicitly returned UK array is reviewable; an absent/invalid one is not.
  if (!nb || !uk || !nbRanges?.length || ukRanges === null) throw new Error('AI_EXAMPLE_HIGHLIGHTS_INVALID');
  return { version: 1, nb: { text: nb, fragments: answer.example_highlights_nb },
    uk: { text: uk, fragments: answer.example_highlights_uk } };
}
export function highlightReview(answer: any, supported: unknown) {
  let valid = false;
  try { proposalHighlights(answer); valid = true; } catch { /* malformed highlights remain pending */ }
  return { status: supported === true && valid ? 'accepted' : 'pending',
    reason: !valid ? 'invalid_fragments' : supported === true ? '' : 'review_rejected' };
}
export function reviewedHighlights(review: any, nb: string, uk: string | null) {
  if (review?.status !== 'accepted') throw new Error('AI_EXAMPLE_HIGHLIGHTS_NOT_REVIEWED');
  if (review.highlight_review?.status === 'pending') {
    const answer = review.approved_proposal?.answer;
    if (answer?.example_nb?.trim() !== nb.trim() || answer?.example_translation_ua?.trim() !== uk?.trim()) {
      throw new Error('AI_EXAMPLE_HIGHLIGHTS_TEXT_CHANGED');
    }
    // Version 0 explicitly carries no approved spans; existing renderers do not highlight it.
    return { version: 0, status: 'pending', nb: { text: nb.trim(), fragments: [] },
      uk: { text: uk?.trim(), fragments: [] } };
  }
  const h = proposalHighlights(review?.approved_proposal?.answer);
  if (h.nb.text !== nb.trim() || h.uk.text !== uk?.trim()) throw new Error('AI_EXAMPLE_HIGHLIGHTS_TEXT_CHANGED');
  return h;
}
export function storedHighlightRanges(text: string, evidence: any, language: 'nb' | 'uk'): HighlightRange[] | null {
  const h = evidence?.example_highlights;
  if (h?.version !== 1 || h[language]?.text !== text || evidence?.review?.status !== 'accepted') return null;
  try {
    const reviewed = reviewedHighlights(evidence.review, h.nb.text, h.uk.text);
    // JSONB reorders object keys; compare values, not serialized object order.
    if (reviewed.nb.text !== h.nb.text || reviewed.uk.text !== h.uk.text ||
        JSON.stringify(reviewed.nb.fragments) !== JSON.stringify(h.nb.fragments) ||
        JSON.stringify(reviewed.uk.fragments) !== JSON.stringify(h.uk.fragments)) return null;
  } catch { return null; }
  return fragmentRanges(text, h[language].fragments);
}
