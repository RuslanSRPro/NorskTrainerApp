// supabase/functions/ai-review-experiment/lexin-partition.ts
// C-1218-31 (D124-a2.2, step A, design rev 4): the experiment of splitting ONE Lexin translation group into learning meanings. The
// model gets the Ukrainian variants of the group and the English variants of the entry (numbered), the entry's explanation and its
// Norwegian examples (with Lexin's Ukrainian where Lexin gives it), and the other groups of the same entry as context. It returns the
// meanings (Ukrainian and English numbers), the excluded variants with a reason, the ambiguous variants, or an abstention.
// Only the experiment calls it; the pipeline does not. Nothing is written. The answer is checked and voted by _shared/sense-partition.ts.
// input.order = 'reverse' shows the Ukrainian variants in the reverse order (renumbered) and maps the answer back: the order of
// the variants must not change the decision.
import { openAiJson, jsonObject } from '../ai-enrichment-worker/openai-json.ts';
import { partitionError, type PartitionAnswer } from '../_shared/sense-partition.ts';

export const LEXIN_PARTITION_VERSION = 'd124_lexin_partition_v1';
export const ABSTAIN_REASONS = ['none', 'mixed_senses', 'contradictory', 'broken_translation', 'no_evidence'] as const;
export const EXCLUSION_REASONS = ['expression', 'unsuitable'] as const;

export const LEXIN_PARTITION_RULE = `A Norwegian word in a learner's dictionary (Lexin). One entry of the word gives a GROUP of Ukrainian translations,
numbered from 0. Lexin lists translations together, but one group may join translations of different meanings. Split the group
into the learning meanings a student studies separately. Use only the data given; do not add facts from other dictionaries.
- One meaning = one use of the Norwegian word. Put together the Ukrainian variants a learner uses for that one use: synonyms,
  aspect partners (perfective / imperfective), reflexive and non-reflexive forms with the same meaning, spelling variants, a
  shorter or longer wording of the same thing. Most groups are ONE meaning.
- Make two meanings only when the Norwegian word is used differently: another action or state, literal versus figurative use,
  other participants or direction, an object of another kind that changes the meaning. The explanation and the Norwegian
  examples are the evidence. Equal or similar Ukrainian words prove nothing either way.
- Every Ukrainian number appears exactly once: in one meaning; or in excluded, with reason "expression" (it translates a fixed
  expression, not the word on its own) or "unsuitable" (it does not translate this Norwegian word); or in ambiguous (it fits more
  than one of the meanings and the data does not say which). Never put a variant into a meaning just to place it somewhere.
- English: the English variants of the entry are numbered from 0. Give each meaning the numbers of the English variants that
  translate THAT meaning; one English variant may serve several meanings; give [] when no English variant fits the meaning.
- If the data does not allow a split (the translations contradict each other or the explanation, the text is broken, the meanings
  cannot be told apart), set insufficient to the reason and give no meanings. Otherwise insufficient is "none".
- The explanation and the examples belong to the whole entry; other_groups are the other translation groups of the same entry and
  are NOT part of this task. The order of the meanings and of the numbers means nothing.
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

// What the model sees: the dictionary data only (no category, no reference, no expected answer).
export function partitionPrompt(c: PartitionCase): string {
  const uk = list(c.input.uk), order = shownOrder(c);
  const data = {
    lemma: c.input.lemma, part_of_speech: c.input.pos,
    ukrainian_group: order.map((g, shown) => ({ n: shown, uk: uk[g] })),
    english_of_entry: list(c.input.en).map((e, n) => ({ n, en: e })),
    explanation_uk: (c.input.explanation_uk ?? '').trim() || null,
    examples: (c.input.examples ?? []).filter((x) => x?.nb?.trim()).map((x) => (x.uk?.trim() ? { nb: x.nb.trim(), uk: x.uk.trim() } : { nb: x.nb.trim() })),
    other_groups: (c.input.other_groups ?? []).map(list).filter((g) => g.length),
  };
  return `${LEXIN_PARTITION_RULE}\n\nDATA:\n${JSON.stringify(data)}`;
}

export function partitionSchema(): Record<string, unknown> {
  const ints = { type: 'array', items: { type: 'integer' } };
  return jsonObject({
    meanings: { type: 'array', items: jsonObject({ uk: ints, en: ints }) },
    excluded: { type: 'array', items: jsonObject({ uk: { type: 'integer' }, reason: { type: 'string', enum: [...EXCLUSION_REASONS] } }) },
    ambiguous: ints,
    insufficient: { type: 'string', enum: [...ABSTAIN_REASONS] },
    reason: { type: 'string' },
  });
}

// The model's answer in the numbers of the group (the shown order mapped back), checked by the shared rules. A protocol error is no vote.
export function partitionFromAnswer(c: PartitionCase, answer: any): { answer: PartitionAnswer | null; protocol: string | null; reason: string } {
  const order = shownOrder(c), n = order.length, enCount = list(c.input.en).length;
  const back = (shown: unknown) => (Number.isInteger(shown) && (shown as number) >= 0 && (shown as number) < n ? order[shown as number] : -1 - Number(shown));
  if (!answer || !Array.isArray(answer.meanings) || !Array.isArray(answer.excluded) || !Array.isArray(answer.ambiguous) ||
      !ABSTAIN_REASONS.includes(answer.insufficient)) return { answer: null, protocol: 'answer_shape', reason: '' };
  const a: PartitionAnswer = {
    senses: answer.meanings.map((m: any) => ({ uk: Array.isArray(m?.uk) ? m.uk.map(back) : m?.uk, en: m?.en })),
    excluded: answer.excluded.map((x: any) => ({ uk: back(x?.uk), reason: x?.reason })),
    ambiguous: answer.ambiguous.map(back),
    insufficient: answer.insufficient === 'none' ? null : answer.insufficient,
  };
  const e = partitionError(a, n, enCount);
  return { answer: e ? null : a, protocol: e, reason: String(answer.reason ?? '').slice(0, 400) };
}

export async function judgeLexinPartition(c: PartitionCase, onRaw?: (a: unknown) => void) {
  const answer = await openAiJson(partitionPrompt(c), partitionSchema(), 'lexin_partition', 1, onRaw);
  return partitionFromAnswer(c, answer);
}
