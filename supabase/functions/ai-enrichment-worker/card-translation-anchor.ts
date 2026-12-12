// supabase/functions/ai-enrichment-worker/card-translation-anchor.ts
// C-1123-35 (agreed 25.11.2026): the example follows the card's own translation. Pure helpers (tested by
// tests/c1123-35-card-translation-anchor.test.mts); index.ts reads the rows and runs the review.

export type CardTranslation = { uk: string; en: string | null; senseRef: string | null };

const value = (r: any) => String((r?.canonical_translation ?? '').trim() || (r?.translation ?? '').trim());
const sourceRank = (r: any) =>
  ({ manual_verified: 0, lexin: 1, ai_fallback: 2 } as Record<string, number>)[String(r?.source ?? '').toLowerCase()] ?? 3;

/** C-1123-48: the card's translation from d10_card_translation_basis_v1 (one row per language: the translation the
 * card shows, with its sense ref) - the same basis as the shown example. */
export function cardTranslationFromBasis(rows: any[]): CardTranslation | null {
  const row = (lang: string) => (rows ?? []).find((r) => r?.language_code === lang && String(r?.value ?? '').trim());
  const uk = row('uk');
  if (!uk) return null;
  const en = row('en');
  return { uk: String(uk.value).trim(), en: en ? String(en.value).trim() : null,
    senseRef: uk.sense_ref == null ? null : String(uk.sense_ref) };
}

/** Fallback only for an expression without a card (C-1123-48): primary rows by source, longer, rank - this is NOT
 * the display rule (no main sense, no Lexin homographs); a card always uses cardTranslationFromBasis. */
export function fallbackTranslationBasis(rows: any[]) {
  const usable = rows.filter((r) => ['primary', 'expression_primary'].includes(String(r?.translation_type)) &&
    value(r) && !r?.enrichment_evidence?.g7_unconfirmed);
  const pick = (lang: string) => usable.filter((r) => r.language_code === lang).sort((a, b) =>
    sourceRank(a) - sourceRank(b) || value(b).length - value(a).length ||
    Number(a.translation_rank ?? 999) - Number(b.translation_rank ?? 999))[0];
  return ['uk', 'en'].flatMap(language_code => {
    const r = pick(language_code);
    if (!r) return [];
    const ref = r.enrichment_evidence?.sense_ref ?? r.enrichment_evidence?.review?.approved_proposal?.answer?.sense_refs?.[0];
    return [{ language_code, value: value(r), source: r.source, entry_id: r.source_entry_id,
      sense_ref: ref == null ? null : String(ref) }];
  });
}

export function pickCardTranslation(rows: any[]): CardTranslation | null {
  return cardTranslationFromBasis(fallbackTranslationBasis(rows));
}

type Kept = { uk: string[]; en: string[]; senseRefs: string[] };

/** The review answer of an example-only item carries the card's translation (the reviewer sees what the learner sees;
 * the approved proposal binds the example to that translation for the card's display). A requested translation is
 * never replaced. */
export function withCardTranslation(answer: any, p: { candidate: { keptTranslation?: Kept }; missing: string[] }): any {
  const kept = p.candidate.keptTranslation;
  if (!kept || !answer || p.missing.includes('translation_ua') || !p.missing.includes('example')) return answer;
  return { ...answer, kept_translation: true, translation_ua: kept.uk,
    ...(p.missing.includes('translation_en') ? {} : { translation_en: kept.en }),
    ...(kept.senseRefs.length && !p.missing.includes('translation_en') ? { sense_refs: kept.senseRefs } : {}) };
}
