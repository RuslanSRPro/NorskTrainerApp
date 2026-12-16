// supabase/functions/ai-enrichment-worker/retained-english.ts
// C-1216-02 (R-EN, decided 16.12.2026): only the Ukrainian of a card is asked for, its English comes from a dictionary and
// was never proven to belong to the selected sense (one Lexin entry covers several senses, a card may have several entries:
// stevne «head for» #31079 and «summons» #17491). A Ukrainian equivalent that passed EVERY check of its own against its own
// explanation is published although that English belongs to another sense. The English is not changed, not replaced and not
// called confirmed: the conflict goes into the evidence (the card is listed in «Проблемні слова»), the order of the
// dictionary rows proves nothing. Before, the Ukrainian was refused and the earlier one retired (gå over styr, c908cebb).
import { contextHasBasis } from './retire-policy.ts';
import { pairsRefusal, translationPairsResult } from './translation-review-policy.ts';

export type RetainedEnglishConflict = { language: 'en'; value: string; source: string; entry_id: string | null; reason: string };
type Input = { context: string; missing: string[]; answer?: any };
const text = (v: unknown) => (typeof v === 'string' ? v.trim() : '');

/** The conflict when the verdict refuses ONLY the dictionary English next to a Ukrainian that passed its own checks, or null. */
export function retainedEnglishConflict(input: Input, raw: any, kind: 'word' | 'expression'): RetainedEnglishConflict | null {
  if (!raw || (raw.same_selected_sense !== false && raw.language_pair_supported !== false)) return null;
  if (!Array.isArray(input.missing) || !input.missing.includes('translation_ua') || input.missing.includes('translation_en')) return null;
  let context: any;
  try { context = JSON.parse(input.context); } catch { return null; }
  const value = text(context?.kept_english_translation), held = context?.retained_language_basis;
  // only a Lexin row: an English the AI wrote or a person verified keeps the pair rule as before
  if (!value || held?.language !== 'en' || held?.source !== 'lexin') return null;
  const uk = input.answer?.translation_ua;
  if (!Array.isArray(uk) || uk.length !== 1 || !text(uk[0])) return null;
  // without an own explanation the English may be the only evidence of the meaning
  if (context.no_definition === true || context.unconfirmed_unit === true || context.usage_context_only === true ||
      !contextHasBasis(context)) return null;
  if (sameEntryAsBasis(context, input.answer, held)) return null;
  // every check of the Ukrainian itself
  if (raw.uk_scope_supported !== true || raw.uk_well_formed !== true) return null;
  if (kind === 'word' ? raw.translation_supported !== true : raw.meaning_uk !== true || raw.natural_uk !== true) return null;
  const pairs = translationPairsResult(input, raw);
  if (!pairs.applicable || pairsRefusal(pairs) !== null) return null;
  const reason = [raw.quality_reason, raw.translation_pairs?.[0]?.reason, raw.reason].map(text).find(Boolean) ??
    'the retained dictionary English is of another sense';
  return { language: 'en', value, source: String(held.source), entry_id: held.entry_id == null ? null : String(held.entry_id),
    reason: reason.slice(0, 400) };
}

// The explanation the Ukrainian was judged by is of the very entry the English comes from: then it is not «the English of
// another sense» but a contradiction inside one entry.
function sameEntryAsBasis(context: any, answer: any, held: any): boolean {
  if (held.entry_id == null) return false;
  const ref = text(answer?.sense_refs?.[0]) || text(answer?.sense_ref);
  const senses = Array.isArray(context.senses) ? context.senses : [];
  const named = senses.filter((s: any) => s?.ref === ref);
  const addresses = senses.length ? (named.length ? named : senses).map((s: any) => s?.address)
    : Array.isArray(context.sources) ? context.sources : [];
  return addresses.some((a: any) => String(a?.provider ?? a?.source ?? '').toLowerCase() === String(held.source).toLowerCase() &&
    (a?.entry_id ?? a?.parent_entry_id) != null && String(a.entry_id ?? a.parent_entry_id) === String(held.entry_id));
}

/** The conflict a stored review recorded, while the card still shows that English. */
export function conflictOfReview(review: any, shownEnglish?: string | null): RetainedEnglishConflict | null {
  const k = review?.retained_language_conflict;
  if (k?.language !== 'en' || !text(k.value)) return null;
  return shownEnglish === undefined || text(shownEnglish) === text(k.value) ? k : null;
}

/** The English an example may be compared with: none when it belongs to another sense. */
export const englishForExample = (en: unknown, review: any): string[] =>
  conflictOfReview(review) || !Array.isArray(en) ? [] : en as string[];

export const RETAINED_PAIR_CONSTRAINT = 'The requested and retained other-language translations must express the same selected main sense of the own basis. The retained language is not authority overriding that basis. Return one translation, never an unpaired second sense.';

/** The context of the example that follows: the published Ukrainian decides its sense, the other-sense English leaves it. */
export function withoutConflictingEnglish(context: string, review: any): string {
  if (!conflictOfReview(review)) return context;
  let c: any;
  try { c = JSON.parse(context); } catch { return context; }
  delete c.kept_english_translation; delete c.retained_language_basis;
  if (Array.isArray(c.translation_constraints)) c.translation_constraints = c.translation_constraints.filter((x: unknown) => x !== RETAINED_PAIR_CONSTRAINT);
  return JSON.stringify(c);
}

// given to the reviewers of words and of expressions
export const RETAINED_ENGLISH_RULE = `RETAINED DICTIONARY ENGLISH: when missing requests translation_ua without translation_en and the context has
kept_english_translation, that English comes from a dictionary and may belong to ANOTHER sense. Judge the Ukrainian ONLY against the
own basis: uk_scope_supported, uk_well_formed, the Ukrainian checks of its pair and the overall check of the Ukrainian (meaning_uk and
natural_uk, or translation_supported) never fail because of the English. An English of another sense or scope sets only
same_selected_sense (and language_pair_supported, when that field exists) false, and quality_reason says what the English means.`;
