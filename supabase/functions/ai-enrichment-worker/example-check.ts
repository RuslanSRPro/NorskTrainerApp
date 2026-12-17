// supabase/functions/ai-enrichment-worker/example-check.ts
// C-1218-09 (the user, 17.12.2026): the chain of an example is judged link by link and the CODE decides: the meaning of the word in
// the Norwegian sentence, the same meaning as the card, the Ukrainian words that carry it, the rest of the sentence, the highlights.
// Asked always, also when the Ukrainian word is the one of the card (one word can have two meanings). The instruction before: for a
// request of the example alone no field made the model say what the word means in the sentence (trykke, yte, få were accepted).
// Switched on only by the review experiment until the comparison is approved; the pipeline sends exactly what it sent before.
import { cardKeepsRule, cardShowsRule } from '../_shared/card-wording.ts';

const text = (v: unknown) => typeof v === 'string' && v.trim() ? v.trim() : null;
const first = (v: unknown) => text(Array.isArray(v) ? v[0] : v);
export const HIGHLIGHT_VERDICTS = ['right', 'part_missing', 'extra_words', 'wrong_words'] as const;

/** what the card shows beside the example: the translation of the answer (new or kept), else the one in the context */
export function cardMeaning(input: { answer?: any; context: string }): { uk: string; en: string | null } | null {
  let c: any = {};
  try { c = JSON.parse(input.context); } catch { return null; }
  const uk = first(input.answer?.translation_ua) ?? text(c?.card_translation?.uk);
  return uk ? { uk, en: first(input.answer?.translation_en) ?? text(c?.card_translation?.en) } : null;
}
/** the explanations of the article with the numbers the reviewer answers by (C-1218-12) */
export function cardExplanations(context: string): Record<string, string> {
  let c: any = {};
  try { c = JSON.parse(context); } catch { return {}; }
  const list = (Array.isArray(c?.senses) && c.senses.length ? c.senses.map((s: any) => s?.definition) : Array.isArray(c?.definitions) ? c.definitions : [])
    .map(text).filter((x: string | null): x is string => x !== null);
  return Object.fromEntries(list.map((d: string, i: number) => [String(i + 1), d]));
}
/** the input of the reviewer: the meaning of the card as data, without the wishes to the translator */
export function withCardMeaning<T extends { answer?: any; context: string; missing: string[] }>(input: T): T & { card_meaning?: unknown } {
  if (!input.missing.includes('example')) return input;
  const meaning = cardMeaning(input);
  const c = JSON.parse(input.context), shown = c.card_translation;
  const wishes = new Set([...(text(shown?.uk) ? [cardShowsRule(shown.uk, text(shown.en))] : []),
    ...(meaning ? [cardKeepsRule(meaning.uk, meaning.en ?? '')] : [])]);
  if (Array.isArray(c.translation_constraints)) c.translation_constraints = c.translation_constraints.filter((r: unknown) => !wishes.has(String(r)));
  return { ...input, context: JSON.stringify(c), ...(meaning ? { card_meaning: meaning } : {}), card_explanations: cardExplanations(input.context) };
}

export const EXAMPLE_CHECK_RULE = `EXAMPLE CHECK. When an example is requested, fill example_check before the verdicts, link by link, in this order:
nb_meaning: what the studied word means in THIS Norwegian sentence, in a few words of your own. Read it from the sentence, not from the card.
nb_sense: the number of the explanation in card_explanations that this use belongs to; 0 when none of them describes it.
card_senses: the numbers of all explanations in card_explanations that card_meaning translates; [] when none of them. Judge the translation by
itself, before you think of the sentence: an explanation the sentence uses is not there only because the sentence uses it. Name an explanation only
when a dictionary would print this translation beside it; a translation rarely renders every explanation of a word.
same_as_card: that is the meaning the card teaches. Equal numbers are no proof: one explanation may join several uses, and the translation of the
card must name the use of this sentence. card_meaning is the translation the learner sees beside the example; the explanation of the
selected sense says how to read it. A figurative use beside a physical one, another act, state or thing, a fixed phrase or another part of
speech is another meaning, also when the sentence comes from the same article and is translated well. An inflected form, another object or
subject, a narrower occasion of the same act is no difference. When no explanation describes the sentence or card_meaning (a short or incomplete article),
compare nb_meaning with card_meaning itself; the missing explanation is no fault of the example.
uk_words: the exact words of the Ukrainian sentence that carry this meaning; "" when Ukrainian naturally has no separate words for it.
uk_same_meaning: a Ukrainian reader understands by uk_words in this sentence what nb_meaning says: the same act, state or thing, the same
quantity, degree, polarity and direction. Judge the words by what they mean in Ukrainian, not by their likeness to the Norwegian or English
word, and never by the fact that they repeat card_meaning. Another word than the card's, another part of speech, the other aspect, an
impersonal sentence or several words for one are right when the meaning is the same. True when uk_words is "" for that natural reason.
uk_natural: a careful Ukrainian editor would leave the sentence as it is: agreement, cases, word combination; no word-for-word copy of a
Norwegian phrase, no meaning said twice. A wording you merely like better is no fault.
rest_exact: every other word of the sentence keeps its meaning, nothing is added or left out. The construction may change, also with a pronoun for a
participant that the Norwegian sentence or the given context names. A participant, cause, circumstance or evaluation found in neither is an addition.
highlight_nb and highlight_uk, each: right | part_missing (a necessary part of the word or of its rendering is not marked) | extra_words (words
of other parts of the sentence are marked too) | wrong_words (the marked words render something else). An empty Ukrainian array is right
exactly when uk_words is "". The auxiliary, reflexive or particle belonging to the word may be marked or not. The second gender form in
parentheses belongs to the Norwegian highlight.
fault: "" when everything is in order, otherwise name the link and what is wrong in it.
example_supported is true only when same_as_card, uk_same_meaning, uk_natural and rest_exact are all true. A wrong highlight never changes them.
`;
export function exampleCheckProperties(): Record<string, unknown> {
  const string = { type: 'string' }, boolean = { type: 'boolean' }, mark = { type: 'string', enum: [...HIGHLIGHT_VERDICTS, 'not_requested'] };
  const properties = { nb_meaning: string, nb_sense: { type: 'integer' }, card_senses: { type: 'array', items: { type: 'integer' } }, same_as_card: boolean, uk_words: string, uk_same_meaning: boolean, uk_natural: boolean, rest_exact: boolean,
    highlight_nb: mark, highlight_uk: mark, fault: string };
  return { example_check: { type: 'object', properties, required: Object.keys(properties), additionalProperties: false } };
}
const LINKS = ['same_as_card', 'uk_same_meaning', 'uk_natural', 'rest_exact'] as const;
/** The code decides: one failed link refuses the example whatever the overall answer says; a missing link is no verdict at all. */
export function applyExampleCheck(input: { missing: string[]; answer?: any; context?: string }, row: any): any {
  if (!input.missing.includes('example')) return row;
  const c = row?.example_check;
  const open = !c || typeof c !== 'object' ? ['example_check'] : [...(text(c.nb_meaning) ? [] : ['nb_meaning']), ...LINKS.filter((k) => typeof c[k] !== 'boolean'),
    ...(Number.isInteger(c.nb_sense) ? [] : ['nb_sense']), ...(Array.isArray(c.card_senses) ? [] : ['card_senses']),
    ...(['highlight_nb', 'highlight_uk'] as const).filter((k) => !(HIGHLIGHT_VERDICTS as readonly string[]).includes(c[k]))];
  if (open.length) return { ...row, example_check_error: open.join(', ') };
  // C-1218-12: the model named «export» for a card «perform» and still wrote same_as_card = true. The numbers are compared by the code.
  // C-1218-13: they can only refuse. Equal, missing or undecided numbers accept nothing: every link must still be true by itself.
  const known = Object.keys(cardExplanations(input.context ?? '')), real = (n: unknown) => known.includes(String(n));
  if ((c.nb_sense !== 0 && !real(c.nb_sense)) || !c.card_senses.every(real)) return { ...row, example_check_error: 'a number that is not in the article' };
  const taught = [...new Set<number>(c.card_senses)], all = known.length > 2 && taught.length === known.length;
  const otherSense = c.nb_sense !== 0 && taught.length > 0 && !taught.includes(c.nb_sense);
  const sense_evidence = otherSense ? 'other' : c.nb_sense === 0 || !taught.length ? 'not_in_article' : all ? 'all_listed' : 'same_number';
  const failed = LINKS.filter((k) => c[k] !== true || (k === 'same_as_card' && otherSense));
  // the words that carry the meaning and the marked words exclude each other: «no words» beside a mark, or an empty mark beside words
  const marked = (Array.isArray(input.answer?.example_highlights_uk) ? input.answer.example_highlights_uk : []).length > 0;
  const uk = c.highlight_uk === 'right' && marked === (text(c.uk_words) !== null), nb = c.highlight_nb === 'right';
  const reason = [row.reason, failed.length ? `EXAMPLE_CHECK_FAILED: ${failed.join(', ')} - ${c.fault || (otherSense ? `the sentence uses explanation ${c.nb_sense}, the card teaches ${taught.join(', ')}` : 'no explanation')}` : ''].filter(Boolean).join(' ');
  return { ...row, example_check: { ...c, sense_evidence, ...(otherSense ? { same_as_card: false, same_as_card_said: c.same_as_card } : {}) }, reason: typeof row.reason === 'string' ? reason : row.reason, example_supported: row.example_supported === true && !failed.length,
    supported: row.supported === true && !failed.length, highlights_nb: row.highlights_nb === true && nb, highlights_uk: row.highlights_uk === true && uk,
    highlights_supported: row.highlights_supported === true && nb && uk };
}
