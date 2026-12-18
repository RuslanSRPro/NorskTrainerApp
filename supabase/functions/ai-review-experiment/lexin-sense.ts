// supabase/functions/ai-review-experiment/lexin-sense.ts
// C-1218-23 (D124, D130): the experiment of the Lexin sense check. Two Lexin entries of one card: the CURRENT one (the meaning
// the card has) and the CANDIDATE (a possible second meaning). The model says whether the candidate is a separate meaning a
// learner studies on its own. Only the experiment calls it; the pipeline does not. Nothing is written.
// The roles stay fixed; only the order in which the two entries are shown changes (input.swap), so the question is the same.
import { openAiJson, jsonObject } from '../ai-enrichment-worker/openai-json.ts';

export const LEXIN_SENSE_VERSION = 'd124_lexin_sense_v1';
export const VERDICTS = ['independent', 'same', 'other_binding', 'insufficient'] as const;
export const BINDING_KINDS = ['homograph', 'part_of_speech', 'expression', 'none'] as const;
export const INSUFFICIENT_REASONS = ['no_evidence', 'broken_translation', 'mixed_senses', 'contradictory', 'none'] as const;
export const DIFFERENCES = ['action', 'direction', 'participants', 'object', 'literal_figurative', 'collocation', 'domain', 'none'] as const;

export const LEXIN_SENSE_RULE = `Two entries of one Norwegian word from a learner's dictionary (Lexin) are given. The entry with role "current" is the
meaning the card already teaches. Decide whether the entry with role "candidate" is a SEPARATE meaning a learner must study on
its own next to it. The order in which the entries are listed means nothing: judge the candidate against the current entry.
Use only the data given; do not add facts from other dictionaries.
verdict:
- independent: the candidate names a lexical meaning of its own. It differs from the current entry in the action or state, the
  direction of the action (give / take), who does what, the kind of result, literal versus figurative use, a collocation that
  changes the meaning, or the subject field. A different object, subject, grammatical construction or field is evidence of a
  separate meaning ONLY when it changes the lexical meaning of the word; different examples of the same action are not separate
  meanings ("read a book" and "read a letter" are one meaning; "open a door" and "open an account" are two).
- same: for a learner the candidate is the current meaning: a synonym, an aspect partner (perfective / imperfective), a grammatical
  form, a stylistic variant, a shorter or longer wording, another spelling, a shade without its own learning value. Equal
  Ukrainian words prove nothing either way: two different meanings can share a Ukrainian word, one meaning can have several.
- other_binding: the candidate belongs elsewhere, not beside the current meaning of this card: another homograph (the entries
  give different homograph numbers, or the data shows another gender or word), another part of speech or a use as another part of
  speech ("used as an adverb"), or a meaning that exists only inside a fixed expression. Name it in other_binding_kind.
- insufficient: the data does not allow a decision: the candidate has neither an explanation nor an example
  (no_evidence), its translation is cut or broken (broken_translation), it joins a meaning equal to the current one with a
  separate meaning and they cannot be told apart from the data (mixed_senses), or the data contradicts itself (contradictory).
  Name it in insufficient_reason. Do not guess.
difference: the difference the verdict independent rests on (none for other verdicts).
reason: one English sentence; quote at most five words of the input.`;

export type LexinEntry = { role: 'current' | 'candidate'; homograph?: number | null; translations_uk: string[];
  translations_en?: string[]; explanation_uk?: string | null; examples?: string[] };
export type LexinCase = { id: string; input: { lemma: string; pos: string; swap?: boolean; entries: LexinEntry[] } };

const list = (v: unknown) => Array.isArray(v) ? v.map((x) => String(x ?? '').trim()).filter(Boolean) : [];
export function lexinCaseError(c: any): string | null {
  const i = c?.input;
  if (typeof c?.id !== 'string' || typeof i?.lemma !== 'string' || !i.lemma.trim() || typeof i?.pos !== 'string') return 'INVALID_CASE';
  if (!Array.isArray(i.entries) || i.entries.length !== 2) return 'TWO_ENTRIES_REQUIRED';
  const roles = i.entries.map((e: any) => e?.role).sort().join(',');
  if (roles !== 'candidate,current') return 'ROLES_CURRENT_AND_CANDIDATE';
  if (i.entries.some((e: any) => !list(e?.translations_uk).length)) return 'TRANSLATION_REQUIRED';
  return null;
}

// What the model sees: the dictionary data and the roles only (no group, no reference, no note whether a case was built).
export function lexinPrompt(c: LexinCase): string {
  const entries = c.input.entries.map((e) => ({ role: e.role, homograph: e.homograph ?? null, translations_uk: list(e.translations_uk),
    translations_en: list(e.translations_en), explanation_uk: (e.explanation_uk ?? '').trim() || null, examples: list(e.examples) }));
  const shown = c.input.swap ? [...entries].reverse() : entries;
  return `${LEXIN_SENSE_RULE}\n\nDATA:\n${JSON.stringify({ lemma: c.input.lemma, part_of_speech: c.input.pos, entries: shown })}`;
}

export function lexinSchema(): Record<string, unknown> {
  const e = (values: readonly string[]) => ({ type: 'string', enum: [...values] });
  return jsonObject({ items: { type: 'array', minItems: 1, maxItems: 1, items: jsonObject({ verdict: e(VERDICTS), other_binding_kind: e(BINDING_KINDS),
    insufficient_reason: e(INSUFFICIENT_REASONS), difference: e(DIFFERENCES), reason: { type: 'string' } }) } });
}

// The code decides whether an answer is a verdict: values outside the lists, or a verdict without its required detail, are none.
export type LexinVerdict = { verdict: typeof VERDICTS[number]; other_binding_kind: string; insufficient_reason: string; difference: string; reason: string };
export function lexinVerdict(answer: unknown): { verdict: LexinVerdict | null; protocol: string | null } {
  const a: any = Array.isArray((answer as any)?.items) && (answer as any).items.length === 1 ? (answer as any).items[0] : null;
  if (!a) return { verdict: null, protocol: 'verdict_missing' };
  const ok = (v: unknown, values: readonly string[]) => typeof v === 'string' && values.includes(v);
  if (!ok(a.verdict, VERDICTS) || !ok(a.other_binding_kind, BINDING_KINDS) || !ok(a.insufficient_reason, INSUFFICIENT_REASONS) ||
      !ok(a.difference, DIFFERENCES) || typeof a.reason !== 'string') return { verdict: null, protocol: 'value_outside_list' };
  if (a.verdict === 'other_binding' && a.other_binding_kind === 'none') return { verdict: null, protocol: 'other_binding_without_kind' };
  if (a.verdict === 'insufficient' && a.insufficient_reason === 'none') return { verdict: null, protocol: 'insufficient_without_reason' };
  if (a.verdict === 'independent' && a.difference === 'none') return { verdict: null, protocol: 'independent_without_difference' };
  return { verdict: { verdict: a.verdict, other_binding_kind: a.other_binding_kind, insufficient_reason: a.insufficient_reason,
    difference: a.difference, reason: a.reason.slice(0, 400) }, protocol: null };
}

export async function judgeLexinSense(c: LexinCase, onRaw?: (a: unknown) => void): Promise<{ verdict: LexinVerdict | null; protocol: string | null }> {
  const answer = await openAiJson(lexinPrompt(c), lexinSchema(), 'lexin_sense', 1, onRaw);
  return lexinVerdict(answer);
}
