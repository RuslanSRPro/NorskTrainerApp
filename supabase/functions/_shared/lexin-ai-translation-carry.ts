// C-1123-47 (26.11.2026): lexin-enrichment-worker rewrites the card's Lexin examples on every analysis (upsert of the
// whole row: translation_uk null, new enrichment_evidence). A Norwegian Lexin sentence without Lexin's own Ukrainian
// pair had been translated by AI (lexin-example-translation-worker, evidence.ai_translation) - the rewrite erased
// that translation, so every analysis translated and reviewed the same sentence again.
// Now an unchanged sentence (same card, same language, same text ignoring case and spaces) keeps its AI translation
// and its ai_translation record. Lexin's own Ukrainian pair always wins (a row that comes with translation_uk is
// written as Lexin gives it). Only rows whose existing translation came through the AI path are carried over.
// Quality gate (agreed 26.11): a translation accepted by the CURRENT review version is kept as it is (the same check
// on the same sentence and the same translation). A translation of an older review version is not kept blindly: it
// goes back to lexin-example-translation-worker as ai_translation_recheck - the worker first reviews that existing
// translation (no new translation); accepted -> kept, refused -> translated anew. Tightening the review = raising
// LEXIN_AI_TRANSLATION_VERSION -> every older translation is re-checked automatically on its card's next analysis.
import { linguisticText } from './example-evidence.ts';

export const LEXIN_AI_TRANSLATION_VERSION = 'd10_lexin_example_ai_translation_v1';

export type LexinExampleRow = {
  language_code?: string | null;
  example_text?: string | null;
  translation_uk?: string | null;
  enrichment_evidence?: Record<string, unknown> | null;
  [key: string]: unknown;
};

export function lexinSentenceKey(value: unknown): string {
  return String(value ?? '').toLowerCase().trim().replace(/\s+/g, ' ');
}

export function carryLexinAiTranslations(
  rows: LexinExampleRow[],
  existing: LexinExampleRow[],
  now: string = new Date().toISOString(),
  currentVersion: string = LEXIN_AI_TRANSLATION_VERSION,
): { rows: LexinExampleRow[]; carried: number; recheck: number } {
  const previous = new Map<string, { uk: string; ai: Record<string, unknown> }>();
  for (const e of existing ?? []) {
    if (e?.language_code !== 'nb' || !linguisticText(e.example_text)) continue;
    const ai = (e.enrichment_evidence as any)?.ai_translation;
    if (!ai || typeof ai !== 'object') continue;
    if (!linguisticText(e.translation_uk)) continue;
    previous.set(lexinSentenceKey(e.example_text), { uk: String(e.translation_uk).trim(), ai });
  }
  let carried = 0;
  let recheck = 0;
  const out = rows.map((r) => {
    if (r?.language_code !== 'nb' || linguisticText(r.translation_uk)) return r;
    const hit = previous.get(lexinSentenceKey(r.example_text));
    if (!hit) return r;
    if ((hit.ai as any).version === currentVersion) {
      carried++;
      return {
        ...r,
        translation_uk: hit.uk,
        enrichment_evidence: { ...(r.enrichment_evidence ?? {}), ai_translation: { ...hit.ai, carried_over_at: now } },
      };
    }
    // older review version: no translation yet, the worker reviews the existing one first
    recheck++;
    return {
      ...r,
      enrichment_evidence: { ...(r.enrichment_evidence ?? {}),
        ai_translation_recheck: { translation_value: hit.uk, previous: hit.ai, queued_at: now } },
    };
  });
  return { rows: out, carried, recheck };
}

// The answer to re-review for an ai_translation_recheck: the approved proposal of the previous review when it is the
// same sentence and translation (it carries the highlight fragments), else the bare pair (highlights empty).
export function recheckAnswer(exampleNb: string, recheck: any): {
  example_nb: string; example_translation_ua: string; example_highlights_nb: string[]; example_highlights_uk: string[];
} | null {
  const uk = String(recheck?.translation_value ?? '').trim();
  if (!linguisticText(uk) || !linguisticText(exampleNb)) return null;
  const a = recheck?.previous?.review?.approved_proposal?.answer;
  const same = a && String(a.example_nb ?? '').trim() === exampleNb.trim() && String(a.example_translation_ua ?? '').trim() === uk;
  const list = (v: unknown) => Array.isArray(v) ? v.map(String).filter((x) => x.trim()) : [];
  return { example_nb: exampleNb.trim(), example_translation_ua: uk,
    example_highlights_nb: same ? list(a.example_highlights_nb) : [], example_highlights_uk: same ? list(a.example_highlights_uk) : [] };
}
