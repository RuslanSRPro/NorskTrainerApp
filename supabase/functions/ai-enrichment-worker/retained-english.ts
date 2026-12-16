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
  const english = unprovenEnglish(input);
  if (!english) return null;
  // every check of the Ukrainian itself
  if (raw.uk_scope_supported !== true || raw.uk_well_formed !== true) return null;
  if (kind === 'word' ? raw.translation_supported !== true : raw.meaning_uk !== true || raw.natural_uk !== true) return null;
  const pairs = translationPairsResult(input, raw);
  if (!pairs.applicable || pairsRefusal(pairs) !== null) return null;
  return { ...english, reason: reasonOf(raw) };
}

const reasonOf = (raw: any): string => ([raw?.quality_reason, raw?.translation_pairs?.[0]?.reason, raw?.reason].map(text).find(Boolean) ??
  'the retained dictionary English is of another sense').slice(0, 400);

/** The Lexin English beside a requested Ukrainian that has an explanation of its own (not of the same entry), or null. */
export function unprovenEnglish(input: Input): Omit<RetainedEnglishConflict, 'reason'> | null {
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
  return { language: 'en', value, source: String(held.source), entry_id: held.entry_id == null ? null : String(held.entry_id) };
}

// C-1216-03 (audit 7c2382e6): seeing the wrong English is enough to spoil the verdict about the Ukrainian. Gemini compared
// «прямувати» (sette kurs mot) with «to summon», its sense taken from the Lexin «summons»; Luna wrote «the Ukrainian matches
// the selected sense» and still set its overall flag false. A refusal that names the language pair is therefore no verdict
// about the Ukrainian: it is judged ONCE more without the English (blindInput), by OpenAI, and that verdict decides.
// Not for a refusal of the OpenAI reviewer whose own checks of the Ukrainian failed: that is a clear answer.
/** the input of the blind review, or null when the refusal needs none */
export function blindInput<T extends Input>(input: T, decision: string | null | undefined, refusal: any, provider: string): T | null {
  if (decision !== 'AI_EXISTING_LANGUAGE_SENSE_MISMATCH' && decision !== 'AI_POS_SENSE_REVIEW_REJECTED') return null;
  const c = refusal?.checks ?? refusal, quality = refusal?.translation_quality ?? c?.translation_quality;
  if (quality?.pair !== false && c?.language_pair_supported !== false) return null;
  if (!unprovenEnglish(input)) return null;
  // the Ukrainian checks by name are in the reason of the quality rule (words) and in checks (expressions)
  const ownFailed = /uk_scope_supported|uk_well_formed|uk_supported/.test(String(quality?.reason ?? '').split(' — ')[0]) ||
    /TRANSLATION_PAIR/.test(String(quality?.reason ?? '')) || c?.uk_scope_supported === false || c?.uk_well_formed === false;
  if (ownFailed && provider !== 'gemini') return null;
  const { translation_en: _en, ...answer } = input.answer ?? {};
  return { ...input, answer, context: withoutEnglish(input.context) };
}

/** The evidence of the blind review bound to the proposal as it was: the stored context still names the English. */
export function blindEvidence(input: Input, blind: any, first: any, accepted: boolean): Record<string, unknown> {
  const proposal = blind?.approved_proposal;
  return { ...blind, blind_review: { reason: reasonOf(first), reviewer: first?.model ?? null },
    ...(accepted ? { language_pair_supported: false,
      ...(blind?.translation_quality ? { translation_quality: { ...blind.translation_quality, pair: false } } : {}),
      retained_language_conflict: { ...unprovenEnglish(input)!, reason: reasonOf({ quality_reason: first?.checks?.quality_reason, reason: first?.reason }) } } : {}),
    ...(proposal ? { approved_proposal: { ...proposal, context: JSON.parse(input.context), answer: JSON.parse(JSON.stringify(input.answer)) } } : {}) };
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

// C-1216-03: for a requested Ukrainian the Lexin English is no constraint (the old text made the generator look for its sense)
export const RETAINED_ENGLISH_CONSTRAINT = 'Translate the selected main sense of the own basis. The retained English comes from a dictionary entry that may cover another sense: it neither chooses nor limits the sense. Return one Ukrainian translation, never an unpaired second sense.';

/** The context of the example that follows: the published Ukrainian decides its sense, the other-sense English leaves it. */
export function withoutConflictingEnglish(context: string, review: any): string {
  return conflictOfReview(review) ? withoutEnglish(context) : context;
}
function withoutEnglish(context: string): string {
  let c: any;
  try { c = JSON.parse(context); } catch { return context; }
  delete c.kept_english_translation; delete c.retained_language_basis;
  if (Array.isArray(c.translation_constraints)) c.translation_constraints = c.translation_constraints.filter((x: unknown) => x !== RETAINED_PAIR_CONSTRAINT && x !== RETAINED_ENGLISH_CONSTRAINT);
  return JSON.stringify(c);
}

// given to the reviewers of words and of expressions
export const RETAINED_ENGLISH_RULE = `RETAINED DICTIONARY ENGLISH: when missing requests translation_ua without translation_en and the context has
kept_english_translation, that English comes from a dictionary and may belong to ANOTHER sense. Judge the Ukrainian ONLY against the
own basis: uk_scope_supported, uk_well_formed, the Ukrainian checks of its pair and the overall check of the Ukrainian (meaning_uk and
natural_uk, or translation_supported) never fail because of the English. An English of another sense or scope sets only
same_selected_sense (and language_pair_supported, when that field exists) false, and quality_reason says what the English means.`;
