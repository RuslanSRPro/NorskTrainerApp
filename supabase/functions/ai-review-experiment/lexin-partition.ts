// supabase/functions/ai-review-experiment/lexin-partition.ts
// C-1218-31 (D124-a2.2, step A, design rev 4), rule and format v2 in C-1218-32 (after the experiment and its check, 18.12): the experiment of splitting ONE Lexin translation group into learning meanings. The
// model gets the Ukrainian variants of the group and the English variants of the entry (numbered), the entry's explanation and its
// Norwegian examples (with Lexin's Ukrainian where Lexin gives it), and the other groups of the same entry as context. It returns the
// meanings (Ukrainian and English numbers), the excluded variants with a reason, the ambiguous variants, or an abstention.
// Only the experiment calls it; the pipeline does not. Nothing is written. The answer is checked and voted by _shared/sense-partition.ts.
// input.order = 'reverse' shows the Ukrainian variants in the reverse order (renumbered) and maps the answer back: the order of
// the variants must not change the decision.
import { openAiJson, jsonObject } from '../ai-enrichment-worker/openai-json.ts';
import { partitionError, type PartitionAnswer, type EvidenceSizes } from '../_shared/sense-partition.ts';

export const LEXIN_PARTITION_VERSION = 'd124_lexin_partition_v3';   // C-1218-33: explanation fragments, constructions
export const ABSTAIN_REASONS = ['none', 'no_evidence', 'broken_translation', 'contradictory', 'cannot_separate'] as const;
export const EXCLUSION_REASONS = ['expression', 'unsuitable', 'broken'] as const;
export const UNRESOLVED_REASONS = ['no_matching_translation', 'in_other_group'] as const;

// C-1218-32: evidence first. The experiment C-1218-31 showed the model building meanings from the Ukrainian or English words and its own
// knowledge of the word (grå, mørk, alder, skarp), almost never abstaining, and leaving empty meanings for uses without a variant.
export const LEXIN_PARTITION_RULE = `A Norwegian word in a learner's dictionary (Lexin). One entry of the word gives a GROUP of Ukrainian translations,
numbered from 0, the English translations of the entry, its explanation (whole, and cut into numbered fragments at commas and
semicolons outside brackets), and numbered Norwegian examples. The fragments only let you point at a piece of the explanation: two
fragments are NOT two meanings by themselves (most explanations list near-synonyms). Work in this order, using ONLY the data given.
1. USES. Find the uses of the Norwegian word that the explanation parts and the Norwegian examples actually show. A use you know
   from elsewhere but that no example or explanation part shows does NOT count here, however real it is.
2. MEANINGS. Two uses are two meanings only when the Norwegian word itself means something different in them and each has its own
   evidence. A figurative use, another object, another construction, or a Ukrainian or English word that fits only one sentence is
   a reason to look closer, NOT a reason to split: "sterke armer" and "sterk kulde" are one meaning; "rive papir" (tear) and "rive
   ost" (grate) are two. Differences between the Ukrainian or English words prove nothing by themselves. Most groups are ONE meaning.
3. UKRAINIAN. Give each meaning its evidence (example and explanation-part numbers) and the Ukrainian variants that translate it
   (at least one). Every Ukrainian number appears exactly once: in one meaning; or in excluded with reason "expression" (it
   translates a fixed expression, not the word alone), "unsuitable" (it does not translate this word), or "broken" (a fragment or
   a damaged text, not a whole translation, e.g. one word cut out of a phrase); or in ambiguous (it fits more than one of the
   meanings and the data does not say which). Never put a variant into a meaning just to place it.
   CONSTRUCTION: when a use exists only inside a construction of the word (a particle or a reflexive with its preposition, a fixed
   phrase: "støtte opp under", "lure seg til"), name that construction in the meaning's "construction"; otherwise "construction" is
   "". A construction is not a free use of the word itself.
4. USE WITHOUT A TRANSLATION. A use shown by the evidence that no variant of this group translates is NOT a meaning: list it in
   unresolved with its evidence and reason "no_matching_translation", or "in_other_group" when one of other_groups translates it.
5. ENGLISH. For each meaning give only the English variants that translate THAT use. An English variant may serve two meanings
   only if it translates each of them. Give [] when no English variant fits; never give an English variant to a meaning because
   it is the only one there.
6. ABSTAIN instead (insufficient, with no meanings) only when the whole group cannot be judged: the variants are fragments or
   damaged (broken_translation); the explanation and examples are missing or do not show the use of the variants (no_evidence);
   the data contradict each other (contradictory); the uses cannot be told apart (cannot_separate). When some variants are good and
   others broken, keep the good ones in a meaning and exclude the broken ones. Otherwise insufficient is "none".
other_groups are the other translation groups of the same entry; they are NOT part of this task. The order of the meanings and
of the numbers means nothing.
reason: one English sentence; quote at most five words of the input.`;

export type PartitionCase = { id: string; input: { lemma: string; pos: string; order?: 'reverse';
  uk: string[]; en: string[]; explanation_uk?: string | null; examples?: { nb: string; uk?: string | null }[]; other_groups?: string[][] } };

const list = (v: unknown) => Array.isArray(v) ? v.map((x) => String(x ?? '').trim()).filter(Boolean) : [];
export function partitionCaseError(c: any): string | null {
  const i = c?.input;
  if (typeof c?.id !== 'string' || typeof i?.lemma !== 'string' || !i.lemma.trim() || typeof i?.pos !== 'string') return 'INVALID_CASE';
  if (!list(i.uk).length) return 'UKRAINIAN_GROUP_REQUIRED';
  if (i.order !== undefined && i.order !== 'reverse') return 'INVALID_ORDER';
  return null;
}

// shown position -> the variant's number in the group
const shownOrder = (c: PartitionCase) => { const n = list(c.input.uk).length; const idx = [...Array(n).keys()]; return c.input.order === 'reverse' ? idx.reverse() : idx; };
// C-1218-33: fragments at «,» and «;» outside brackets (the whole explanation is shown too; a fragment boundary proves nothing). Before:
// parts at «;» only - «предмет, діло» (ting) was one part, so the second use had nothing to point at.
export function explanationFragments(text: string | null | undefined): string[] {
  const out: string[] = []; let depth = 0, cur = '';
  for (const ch of String(text ?? '')) {
    if (ch === '(') depth++; else if (ch === ')') depth = Math.max(0, depth - 1);
    if ((ch === ',' || ch === ';') && depth === 0) { out.push(cur); cur = ''; } else cur += ch;
  }
  out.push(cur);
  return out.map((x) => x.replace(/\s+/g, ' ').trim()).filter(Boolean);
}
const explanationParts = (c: PartitionCase) => explanationFragments(c.input.explanation_uk);
const examplesOf = (c: PartitionCase) => (c.input.examples ?? []).filter((x) => x?.nb?.trim());
// C-1218-34: a repeated Norwegian sentence (case and spaces aside) is one example: alias = its first occurrence
export const evidenceSizes = (c: PartitionCase): EvidenceSizes => {
  const nb = examplesOf(c).map((x) => x.nb.toLowerCase().replace(/\s+/g, ' ').trim());
  return { examples: nb.length, explanation: explanationParts(c).length, example_alias: nb.map((s) => nb.indexOf(s)) };
};

// What the model sees: the dictionary data only (no category, no reference, no expected answer).
export function partitionPrompt(c: PartitionCase): string {
  const uk = list(c.input.uk), order = shownOrder(c);
  const data = {
    lemma: c.input.lemma, part_of_speech: c.input.pos,
    ukrainian_group: order.map((g, shown) => ({ n: shown, uk: uk[g] })),
    english_of_entry: list(c.input.en).map((e, n) => ({ n, en: e })),
    explanation_whole: (c.input.explanation_uk ?? '').trim() || null,
    explanation_fragments: explanationParts(c).map((text, n) => ({ n, text })),
    examples: examplesOf(c).map((x, n) => (x.uk?.trim() ? { n, nb: x.nb.trim(), uk: x.uk.trim() } : { n, nb: x.nb.trim() })),
    other_groups: (c.input.other_groups ?? []).map(list).filter((g) => g.length),
  };
  return `${LEXIN_PARTITION_RULE}\n\nDATA:\n${JSON.stringify(data)}`;
}

export function partitionSchema(): Record<string, unknown> {
  const ints = { type: 'array', items: { type: 'integer' } };
  const evidence = jsonObject({ examples: ints, explanation: ints });
  return jsonObject({
    meanings: { type: 'array', items: jsonObject({ evidence, uk: { type: 'array', items: { type: 'integer' }, minItems: 1 }, en: ints, construction: { type: 'string' } }) },
    unresolved: { type: 'array', items: jsonObject({ evidence, reason: { type: 'string', enum: [...UNRESOLVED_REASONS] } }) },
    excluded: { type: 'array', items: jsonObject({ uk: { type: 'integer' }, reason: { type: 'string', enum: [...EXCLUSION_REASONS] } }) },
    ambiguous: ints,
    insufficient: { type: 'string', enum: [...ABSTAIN_REASONS] },
    reason: { type: 'string' },
  });
}

// The model's answer in the numbers of the group, checked by the shared rules. C-1218-32: every shown Ukrainian number is checked
// BEFORE it is mapped back from the shown order - a number outside the group is an error, never turned into an existing one (the
// check of 18.12: [-1, 1] was taken as [0, 1]). A protocol error is no vote.
export function partitionFromAnswer(c: PartitionCase, answer: any): { answer: PartitionAnswer | null; protocol: string | null; reason: string } {
  const order = shownOrder(c), n = order.length, enCount = list(c.input.en).length;
  const fail = (protocol: string) => ({ answer: null, protocol, reason: String(answer?.reason ?? '').slice(0, 400) });
  if (!answer || !Array.isArray(answer.meanings) || !Array.isArray(answer.excluded) || !Array.isArray(answer.ambiguous) ||
      !Array.isArray(answer.unresolved) || !ABSTAIN_REASONS.includes(answer.insufficient)) return fail('answer_shape');
  const shownNumbers = [...answer.meanings.flatMap((m: any) => (Array.isArray(m?.uk) ? m.uk : [])), ...answer.excluded.map((x: any) => x?.uk), ...answer.ambiguous];
  for (const v of shownNumbers) if (!(Number.isInteger(v) && v >= 0 && v < n)) return fail(`invented Ukrainian variant ${v}`);
  const back = (shown: number) => order[shown];
  const a: PartitionAnswer = {
    senses: answer.meanings.map((m: any) => ({ uk: Array.isArray(m?.uk) ? m.uk.map(back) : m?.uk, en: m?.en, evidence: m?.evidence,
      construction: typeof m?.construction === 'string' && m.construction.trim() ? m.construction.trim() : null })),
    unresolved: answer.unresolved.map((x: any) => ({ evidence: x?.evidence, reason: x?.reason })),
    excluded: answer.excluded.map((x: any) => ({ uk: back(x.uk), reason: x?.reason })),
    ambiguous: answer.ambiguous.map(back),
    insufficient: answer.insufficient === 'none' ? null : answer.insufficient,
  };
  const e = partitionError(a, n, enCount, evidenceSizes(c));
  return e ? fail(e) : { answer: a, protocol: null, reason: String(answer.reason ?? '').slice(0, 400) };
}

export async function judgeLexinPartition(c: PartitionCase, onRaw?: (a: unknown) => void) {
  const answer = await openAiJson(partitionPrompt(c), partitionSchema(), 'lexin_partition', 1, onRaw);
  return partitionFromAnswer(c, answer);
}
