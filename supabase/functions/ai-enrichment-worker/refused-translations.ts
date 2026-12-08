// supabase/functions/ai-enrichment-worker/refused-translations.ts
// C-1207-11 (decided 08.12.2026, class 2 after «sterk bøyning»): G7 refused «сильне відмінювання» with the advice «сильне
// дієвідмінювання»; the generation that followed did not get the reason, wrote the same translation with another example and
// the review accepted it. Two rules, both without a new model call:
//  1. the reason of the refusal of the old translation goes to the generation as reviewer feedback (g7FeedbackFor);
//  2. a translation that a semantic review already refused for this card, basis and senses in this job and rules version is
//     not accepted again by another review (repeatedRefusedTranslation): the example and its highlights are not part of it,
//     so a corrected example of a good translation still passes. A refusal rests on the translation only when its evidence
//     names the translation (d10_ai_review_refused_translations_v1).
export type RefusedTranslation = { id: string; path: string; refusal_code: string; translation_ua: unknown;
  translation_en: unknown; sense_refs: unknown; review_evidence?: any };
const norm = (x: unknown): string[] => Array.isArray(x)
  ? x.map((v) => String(v ?? '').trim().toLowerCase().replace(/\s+/g, ' ')).filter(Boolean).sort() : [];
const same = (a: string[], b: string[]) => a.length === b.length && a.every((v, i) => v === b[i]);

/** The refused translation the answer repeats (the same translations in both languages and the same senses), or null. */
export function repeatedRefusedTranslation(answer: any, refused: readonly RefusedTranslation[]): RefusedTranslation | null {
  const ua = norm(answer?.translation_ua), en = norm(answer?.translation_en), refs = norm(answer?.sense_refs);
  if (!ua.length && !en.length) return null;
  return refused.find((r) => same(ua, norm(r.translation_ua)) && same(en, norm(r.translation_en)) &&
    same(refs, norm(r.sense_refs))) ?? null;
}
export function repeatedRefusalDecision(r: RefusedTranslation): { code: string; evidence: unknown } {
  const reason = String(r.review_evidence?.reason ?? '').slice(0, 700);
  return { code: r.refusal_code, evidence: { ...(r.review_evidence ?? {}),
    repeat_of_refused_translation: { continuation_id: r.id, path: r.path },
    reason: `REPEATED_REFUSED_TRANSLATION: this translation was already refused for the same basis and senses. ${reason}`.slice(0, 900) } };
}

/** The feedback for the first generation after an old translation failed today's review (G7). */
export function g7FeedbackFor(g7Old: { rows?: Array<{ language_code?: string; translation?: string }>; reason?: string } | undefined): string | null {
  if (!g7Old) return null;
  const by = (lang: string) => (g7Old.rows ?? []).filter((r) => r.language_code === lang && r.translation).map((r) => `«${r.translation}»`).join(', ');
  const uk = by('uk'), en = by('en');
  const judged = [uk && `uk ${uk}`, en && `en ${en}`].filter(Boolean).join(' / ');
  const reason = String(g7Old.reason ?? '').trim();
  if (!judged && !reason) return null;
  return `The existing AI translation was refused by today's review${judged ? ` (${judged})` : ''}. Reviewer's reason: ${reason || 'not given'}. ` +
    'Do not return a refused translation again; repair the identified error and keep to the meaning basis of the context.';
}
