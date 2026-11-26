// C-1123-47 (26.11.2026): lexin-enrichment-worker rewrites the card's Lexin examples on every analysis (upsert of the
// whole row: translation_uk null, new enrichment_evidence). A Norwegian Lexin sentence without Lexin's own Ukrainian
// pair had been translated by AI (lexin-example-translation-worker, evidence.ai_translation) - the rewrite erased
// that translation, so every analysis translated and reviewed the same sentence again.
// Now an unchanged sentence (same card, same language, same text ignoring case and spaces) keeps its AI translation
// and its ai_translation record. Lexin's own Ukrainian pair always wins (a row that comes with translation_uk is
// written as Lexin gives it). Only rows whose existing translation came through the AI path are carried over.
import { linguisticText } from './example-evidence.ts';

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
): { rows: LexinExampleRow[]; carried: number } {
  const previous = new Map<string, { uk: string; ai: Record<string, unknown> }>();
  for (const e of existing ?? []) {
    if (e?.language_code !== 'nb' || !linguisticText(e.example_text)) continue;
    const ai = (e.enrichment_evidence as any)?.ai_translation;
    if (!ai || typeof ai !== 'object') continue;
    if (!linguisticText(e.translation_uk)) continue;
    previous.set(lexinSentenceKey(e.example_text), { uk: String(e.translation_uk).trim(), ai });
  }
  let carried = 0;
  const out = rows.map((r) => {
    if (r?.language_code !== 'nb' || linguisticText(r.translation_uk)) return r;
    const hit = previous.get(lexinSentenceKey(r.example_text));
    if (!hit) return r;
    carried++;
    return {
      ...r,
      translation_uk: hit.uk,
      enrichment_evidence: { ...(r.enrichment_evidence ?? {}), ai_translation: { ...hit.ai, carried_over_at: now } },
    };
  });
  return { rows: out, carried };
}
