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

// C-1201-03: unchanged content is reusable only under the current review rules.
export const LEXIN_AI_TRANSLATION_VERSION = 'd10_lexin_example_ai_translation_v2';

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
  // C-1127: the decision "this pair fits the card's translation" (card_sense_check) of an unchanged pair goes on too:
  // the rewrite of the Lexin rows would erase it and the same pair would be reviewed again in every analysis
  const checks = new Map<string, { uk: string; check: Record<string, unknown> }>();
  for (const e of existing ?? []) {
    const check = (e?.enrichment_evidence as any)?.card_sense_check;
    if (e?.language_code === 'nb' && check && typeof check === 'object' && linguisticText(e.translation_uk) && linguisticText(e.example_text)) {
      checks.set(lexinSentenceKey(e.example_text), { uk: String(e.translation_uk).trim(), check });
    }
  }
  for (const e of existing ?? []) {
    if (e?.language_code !== 'nb' || !linguisticText(e.example_text)) continue;
    const ai = (e.enrichment_evidence as any)?.ai_translation;
    if (!ai || typeof ai !== 'object') continue;
    if (!linguisticText(e.translation_uk)) continue;
    previous.set(lexinSentenceKey(e.example_text), { uk: String(e.translation_uk).trim(), ai });
  }
  let carried = 0;
  let recheck = 0;
  const withCheck = (r: LexinExampleRow): LexinExampleRow => {
    const hit = r?.language_code === 'nb' ? checks.get(lexinSentenceKey(r.example_text)) : undefined;
    if (!hit || !linguisticText(r.translation_uk) || String(r.translation_uk).trim() !== hit.uk) return r;
    return { ...r, enrichment_evidence: { ...(r.enrichment_evidence ?? {}), card_sense_check: hit.check } };
  };
  const out = rows.map((r) => withCheck(carryOne(r)));
  return { rows: out, carried, recheck };
  function carryOne(r: LexinExampleRow): LexinExampleRow {
    if (r?.language_code !== 'nb' || linguisticText(r.translation_uk)) return r;
    const hit = previous.get(lexinSentenceKey(r.example_text));
    if (!hit) return r;
    if ((hit.ai as any).version === currentVersion) {
      carried++;
      // R5: the check of an earlier analysis does not travel with the carry - step 12 checks it again in this one
      const { carry_check: _old, ...ai } = hit.ai as Record<string, unknown>;
      return {
        ...r,
        translation_uk: hit.uk,
        enrichment_evidence: { ...(r.enrichment_evidence ?? {}), ai_translation: { ...ai, carried_over_at: now } },
      };
    }
    // older review version: no translation yet, the worker reviews the existing one first
    recheck++;
    return {
      ...r,
      enrichment_evidence: { ...(r.enrichment_evidence ?? {}),
        ai_translation_recheck: { translation_value: hit.uk, previous: hit.ai, queued_at: now } },
    };
  }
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

// R5 (27.11.2026, agreed: a carried translation is a candidate, checked by content): every analysis is a rewrite
// (audit_rewrite_ai), so a carried translation is checked in every analysis - by WHAT its review saw. Its review
// (ai_translation.review.approved_proposal.context) and today's context (article, source forms, the card's own
// translation) are compared key-order independent: the same -> nothing to review again (no AI call, the same input
// gets the same decision); different (the article, the card's sense or translation changed) -> the existing
// translation is reviewed as a candidate; refused -> translated anew. The old translation stays until a replacement
// is accepted (agreed R2 condition: old data replaced only after a successful review).
export function canonicalJson(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(',')}]`;
  if (value && typeof value === 'object') {
    return `{${Object.keys(value as Record<string, unknown>).sort()
      .filter((k) => (value as any)[k] !== undefined)
      .map((k) => `${JSON.stringify(k)}:${canonicalJson((value as any)[k])}`).join(',')}}`;
  }
  return JSON.stringify(value ?? null);
}

// C-1216-23: when a source was downloaded is not what the review saw. An audit downloads the article again, so with the
// time inside the context no unchanged translation was ever "same_context" (control runs 16.12: 98 re-checks, 98 had it).
const DOWNLOAD_TIME_KEYS = new Set(['fetched_at', 'source_fetched_at']);
export function withoutDownloadTimes(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(withoutDownloadTimes);
  if (!value || typeof value !== 'object') return value;
  return Object.fromEntries(Object.entries(value as Record<string, unknown>)
    .filter(([k]) => !DOWNLOAD_TIME_KEYS.has(k)).map(([k, v]) => [k, withoutDownloadTimes(v)]));
}

export type CarryState = 'not_carried' | 'same_context' | 'context_changed';
export function carriedTranslationState(evidence: any, currentContext: string,
  currentVersion: string = LEXIN_AI_TRANSLATION_VERSION): CarryState {
  const ai = evidence?.ai_translation;
  if (!ai || typeof ai !== 'object' || !ai.carried_over_at || ai.version !== currentVersion) return 'not_carried';
  const stored = ai?.review?.approved_proposal?.context;
  if (!stored || typeof stored !== 'object') return 'context_changed';
  const seen = (context: unknown) => canonicalJson(withoutDownloadTimes(context));
  try { return seen(stored) === seen(JSON.parse(currentContext)) ? 'same_context' : 'context_changed'; }
  catch { return 'context_changed'; }
}

// R5 / C-1123-35 rule for the Lexin sentence too: the learner sees the card's translation next to the example, so the
// Ukrainian sentence renders the target by that translation. The card's translation is part of the context: when it
// changes (R2 main sense, a new Lexin pair), every carried translation of the card is checked again.
export function withCardTranslation(context: string, uk: string | null, en: string | null): string {
  if (!linguisticText(uk)) return context;
  try {
    const parsed = JSON.parse(context);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return context;
    const u = String(uk).trim(), e = linguisticText(en) ? String(en).trim() : null;
    parsed.card_translation = { uk: u, ...(e ? { en: e } : {}) };
    parsed.translation_constraints = [...(Array.isArray(parsed.translation_constraints) ? parsed.translation_constraints : []),
      `The card shows the translation «${u}»${e ? ` / «${e}»` : ''}: in the Ukrainian sentence render the target by «${u}» in a ` +
      'suitable grammatical form; a close synonym of the same sense only where that would be unnatural. A sentence where the ' +
      'target has another sense than the card\'s translation is not a translation of this card\'s example.'];
    return JSON.stringify(parsed);
  } catch { return context; }
}
