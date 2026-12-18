// supabase/functions/_shared/sense-partition.ts
// C-1218-30 (D124-a2.2, step A of design rev 4): how the reviewer's answers about ONE Lexin group become one decision. A Lexin group
// («;» of Lexin) is a coordinate, not a learning sense: the reviewer says which Ukrainian variants of the group form one sense,
// which English variants of the entry belong to each sense, and which variants are excluded (an expression, unsuitable). Pure
// functions; nothing calls them until the reference and the experiment of step A are approved.
//   check   - (C-1218-31: an abstention «insufficient» is an answer and needs no complete partition; a variant may be left «ambiguous»,
//             unbound; the English of a sense must be a list without repeats.) An answer is a protocol error (no vote, like a technical failure) when an index is not a whole number of the group
//             or the entry (invented), a Ukrainian variant is given twice (in two senses, or in a sense and excluded), a Ukrainian
//             variant is missing (lost silently), or a sense has no Ukrainian variant. An English variant MAY belong to several
//             senses: English is polysemous too (fryse: «freeze» for «замерзати» and «заморожувати»; alder: «age» for «вік» and «доба»).
//   compare - by sets, never by order: the order of the senses, of the variants inside a sense and of the English does not count.
//   vote    - the parts are voted separately (C-1218-30, the check of 18.12): the Ukrainian partition with its exclusions
//             (2 agreeing answers of 3); among the answers that agree on it, the English of each sense (2 agreeing, else no
//             English for that sense - never a guess) and the reason of each exclusion (else «unclear»). A claim of insufficient
//             data is about the basis: check_basis, not outvoted. One valid answer only -> too_few; none -> failed.

export type ExclusionReason = 'expression' | 'unsuitable' | 'broken';   // C-1218-32: broken = a fragment or damaged text, not a whole translation
export type Evidence = { examples: number[]; explanation: number[] };
export type PartitionAnswer = {
  // C-1218-32: each meaning names its evidence (numbers of the Norwegian examples / explanation parts) when the data has any
  // C-1218-33: construction = the use exists only inside a construction of the word («støtte opp under», «lure seg til»): it belongs to
  // the expression mechanism, never to a word sense on the screen
  senses: { uk: number[]; en: number[]; evidence?: Evidence; construction?: string | null }[];
  // C-1218-32: a use shown by the evidence that no variant of this group translates (no_matching_translation) or that another group
  // of the entry translates (in_other_group): never a meaning, never published, kept for the completion of translations
  unresolved?: { evidence: Evidence; reason: 'no_matching_translation' | 'in_other_group' }[];
  excluded?: { uk: number; reason: ExclusionReason }[];
  // C-1218-31: a Ukrainian variant that may belong to more than one sense of the group («пробуджувати»: wake / arouse) and that the
  // data does not bind: kept unbound and accounted for, never forced into one sense, never published in a sense
  ambiguous?: number[];
  insufficient?: string | null;
};
export type PartitionVote = PartitionAnswer | 'failed';
// C-1218-33: the evidence of a sense survives the vote (the union of what the agreeing answers named) and goes on to the later steps.
// C-1218-34 (the reviewer's check of 18.12, reproduced on the code without a model):
//   examples      - the votes are counted for each example of each sense (example_support). An example supports a sense when 2 agreeing
//                   answers name it for that sense. An example that supports two senses of the group is shared: a sentence may show two
//                   uses, but then the use inside it must be told apart - it is checked, never taken as the own example of either sense.
//                   example_state: own (an example of its own) / shared (only shared ones) / unagreed (named, but by fewer than 2 answers -
//                   «every answer named some example» proved nothing: №0/№1/№2) / none. example_backed = example_state 'own'. Repeated
//                   Norwegian sentences of the entry count as one example (og: the same sentence with and without a translation).
//   construction  - two decisions, voted apart: does the use belong to a construction (construction_state), and to which one (construction,
//                   2 equal names after normalising). All agreeing answers say construction: named / unnamed (the names differ - «ta med»,
//                   «ta med seg», «ta med noen»: still a construction, the name is to be checked); some of them: disputed (the basis is
//                   checked); none: free. Disagreement on the name is never a proof of a free use.
export type ExampleState = 'own' | 'shared' | 'unagreed' | 'none';
export type ConstructionState = 'free' | 'named' | 'unnamed' | 'disputed';
export type PartitionSense = { uk: number[]; en: number[] | null; en_agreed: boolean; evidence?: Evidence; example_backed?: boolean;
  example_support?: { example: number; votes: number }[]; example_state?: ExampleState; own_examples?: number[];
  construction?: string | null; construction_state?: ConstructionState; construction_votes?: number };
export type PartitionDecision = {
  decision: 'partitioned' | 'check_basis' | 'uncertain' | 'too_few' | 'failed';
  senses: PartitionSense[]; excluded: { uk: number; reason: ExclusionReason | 'unclear' }[]; ambiguous: number[];
  // C-1218-32: uses without a translation in the group, named by 2 agreeing answers. C-1218-33: answers name the same use when their evidence
  // shares an example or an explanation fragment (not only when it is equal); reasons that differ give «conflict» - checked, never generated
  // C-1218-34: linked 'chain' = the items were joined through a third one ([0], [0,1], [1]): two items of the use share nothing, so the
  // answers did not show one use - needs_check (as a conflict), never a basis for completing a translation
  unresolved: { evidence: Evidence; reason: 'no_matching_translation' | 'in_other_group' | 'conflict'; linked?: 'direct' | 'chain'; needs_check?: boolean }[];
  unstable: boolean; incomplete: boolean; protocol_errors: string[];
  // C-1218-31: two or more answers agree on a partition, and a claim of insufficient data stops it (counted in the experiment)
  blocked_by_insufficient: boolean;
};
export const PARTITION_VOTES = 3;

const whole = (n: unknown, size: number) => Number.isInteger(n) && (n as number) >= 0 && (n as number) < size;
const setKey = (xs: number[]) => [...xs].sort((a, b) => a - b).join(',');

/** null = a valid answer; otherwise the protocol error */
// sizes of the evidence (examples, explanation parts); when given, every meaning must name existing evidence (C-1218-32)
// C-1218-34: example_alias[i] = the first example with the same Norwegian sentence (a repeated sentence is one example, not two proofs)
export type EvidenceSizes = { examples: number; explanation: number; example_alias?: number[] };
const evidenceError = (e: any, sizes: EvidenceSizes, where: string): string | null => {
  if (!e || typeof e !== 'object' || !Array.isArray(e.examples) || !Array.isArray(e.explanation)) return `${where}: evidence is not given`;
  for (const x of e.examples) if (!whole(x, sizes.examples)) return `${where}: invented example ${x}`;
  for (const x of e.explanation) if (!whole(x, sizes.explanation)) return `${where}: invented explanation part ${x}`;
  if (sizes.examples + sizes.explanation > 0 && !e.examples.length && !e.explanation.length) return `${where}: no evidence named`;
  return null;
};
export function partitionError(a: PartitionAnswer, ukCount: number, enCount: number, sizes?: EvidenceSizes): string | null {
  if (!a || !Array.isArray(a.senses)) return 'no senses';
  // C-1218-31: an honest abstention is an answer, not a failure - it needs no complete partition
  if (typeof a.insufficient === 'string' && a.insufficient.trim()) return null;
  const seen = new Map<number, string>();
  for (const [i, s] of a.senses.entries()) {
    if (!Array.isArray(s?.uk) || !s.uk.length) return `sense ${i} has no Ukrainian variant`;
    if (sizes) { const ee = evidenceError(s.evidence, sizes, `sense ${i}`); if (ee) return ee; }
    for (const u of s.uk) {
      if (!whole(u, ukCount)) return `invented Ukrainian variant ${u}`;
      if (seen.has(u)) return `Ukrainian variant ${u} given twice`;
      seen.set(u, 'sense');
    }
    // C-1218-31: the English of a sense is a list (empty = no English of its own); a missing field or another type is an error
    if (!('en' in (s as object))) return `sense ${i} has no English field`;
    if (!Array.isArray(s.en)) return `English of sense ${i} is not a list`;
    if (new Set(s.en).size !== s.en.length) return `English variant repeated inside sense ${i}`;
    for (const e of s.en) {
      if (!whole(e, enCount)) return `invented English variant ${e}`;
    }
  }
  for (const x of a.excluded ?? []) {
    if (!whole(x?.uk, ukCount)) return `invented excluded variant ${x?.uk}`;
    if (seen.has(x.uk)) return `Ukrainian variant ${x.uk} given twice`;
    if (!['expression', 'unsuitable', 'broken'].includes(x.reason)) return `unknown exclusion reason ${x.reason}`;
    seen.set(x.uk, 'excluded');
  }
  if (a.ambiguous !== undefined && !Array.isArray(a.ambiguous)) return 'ambiguous is not a list';
  for (const u of a.ambiguous ?? []) {
    if (!whole(u, ukCount)) return `invented ambiguous variant ${u}`;
    if (seen.has(u)) return `Ukrainian variant ${u} given twice`;
    seen.set(u, 'ambiguous');
  }
  for (let u = 0; u < ukCount; u++) if (!seen.has(u)) return `Ukrainian variant ${u} lost`;
  if (a.unresolved !== undefined && !Array.isArray(a.unresolved)) return 'unresolved is not a list';
  for (const [i, x] of (a.unresolved ?? []).entries()) {
    if (!['no_matching_translation', 'in_other_group'].includes((x as any)?.reason)) return `unknown unresolved reason ${(x as any)?.reason}`;
    if (sizes) { const ee = evidenceError(x.evidence, sizes, `unresolved ${i}`); if (ee) return ee; }
  }
  return null;
}

// the Ukrainian partition with its exclusions, as sets
const ukShape = (a: PartitionAnswer) => JSON.stringify({ s: a.senses.map((s) => setKey(s.uk)).sort(), x: setKey((a.excluded ?? []).map((x) => x.uk)), a: setKey(a.ambiguous ?? []) });

// C-1218-34: a construction name compared without case, brackets, dots and extra spaces («ta med (seg)» = «ta med seg»); the names are
// not merged any further (prefixes, placeholders) - two different names give 'unnamed', which is checked, not guessed
export const constructionName = (x: string | null | undefined): string =>
  String(x ?? '').toLowerCase().replace(/[()\[\]…]|\.{2,}/g, ' ').replace(/\s+/g, ' ').trim();

export function partitionDecision(votes: PartitionVote[], ukCount: number, enCount: number, sizes?: EvidenceSizes): PartitionDecision {
  const canon = (e: number) => sizes?.example_alias?.[e] ?? e;
  const errors: string[] = [];
  const valid: PartitionAnswer[] = [];
  for (const v of votes) {
    if (v === 'failed') continue;
    const e = partitionError(v, ukCount, enCount, sizes);
    if (e) errors.push(e); else valid.push(v);
  }
  const incomplete = valid.length < PARTITION_VOTES;
  let blocked = false;
  const out = (decision: PartitionDecision['decision'], unstable: boolean, senses: PartitionSense[] = [], excluded: PartitionDecision['excluded'] = [], ambiguous: number[] = [], unresolved: PartitionDecision['unresolved'] = []): PartitionDecision =>
    ({ decision, senses, excluded, ambiguous, unresolved, unstable, incomplete, protocol_errors: errors, blocked_by_insufficient: blocked });
  if (!valid.length) return out('failed', false);
  const abstained = (a: PartitionAnswer) => typeof a.insufficient === 'string' && !!a.insufficient.trim();
  if (valid.some(abstained)) {
    const content = valid.filter((a) => !abstained(a)).map(ukShape);
    blocked = content.some((s) => content.filter((x) => x === s).length >= 2);
    return out('check_basis', valid.some((a) => !abstained(a)));
  }
  if (valid.length < 2) return out('too_few', false);
  const shapes = new Map<string, PartitionAnswer[]>();
  for (const a of valid) shapes.set(ukShape(a), [...(shapes.get(ukShape(a)) ?? []), a]);
  const [, agree] = [...shapes.entries()].sort((x, y) => y[1].length - x[1].length)[0];
  if (agree.length < 2) return out('uncertain', true);
  const unstable = agree.length !== valid.length;
  // each sense of the agreed partition, in the order of its first Ukrainian variant (the order of Lexin)
  const senses = agree[0].senses.map((s) => [...s.uk].sort((a, b) => a - b)).sort((a, b) => a[0] - b[0]).map((uk) => {
    const k = setKey(uk);
    const ens = agree.map((a) => setKey(a.senses.find((s) => setKey(s.uk) === k)!.en ?? []));
    const top = [...new Set(ens)].map((e) => [e, ens.filter((x) => x === e).length] as const).sort((x, y) => y[1] - x[1])[0];
    const agreed = top[1] >= 2;
    const own = agree.map((a) => a.senses.find((s) => setKey(s.uk) === k)!);
    const evidence = { examples: [...new Set(own.flatMap((s) => s.evidence?.examples ?? []))].sort((a, b) => a - b),
      explanation: [...new Set(own.flatMap((s) => s.evidence?.explanation ?? []))].sort((a, b) => a - b) };
    const cons = own.map((s) => constructionName(s.construction));
    const consVotes = cons.filter(Boolean).length;
    const consTop = [...new Set(cons.filter(Boolean))].find((c) => cons.filter((x) => x === c).length >= 2) ?? null;
    const construction_state: ConstructionState = consVotes === 0 ? 'free' : consVotes < own.length ? 'disputed' : consTop ? 'named' : 'unnamed';
    const support = new Map<number, number>();
    for (const s of own) for (const e of new Set((s.evidence?.examples ?? []).map(canon))) support.set(e, (support.get(e) ?? 0) + 1);
    return { uk, en: agreed && top[0] ? top[0].split(',').map(Number) : null, en_agreed: agreed, evidence,
      example_support: [...support.entries()].sort((a, b) => a[0] - b[0]).map(([example, votes]) => ({ example, votes })),
      construction: consTop, construction_state, construction_votes: consVotes };
  }).map((s, i, all) => {
    const supported = (x: PartitionSense) => x.example_support!.filter((e) => e.votes >= 2).map((e) => e.example);
    const mine = supported(s), others = new Set(all.filter((_, j) => j !== i).flatMap(supported));
    const own_examples = mine.filter((e) => !others.has(e));
    const example_state: ExampleState = own_examples.length ? 'own' : mine.length ? 'shared' : s.example_support!.length ? 'unagreed' : 'none';
    return { ...s, own_examples, example_state, example_backed: example_state === 'own' };
  });
  const excluded = [...new Set(agree.flatMap((a) => (a.excluded ?? []).map((x) => x.uk)))].sort((a, b) => a - b).map((u) => {
    const rs = agree.map((a) => a.excluded!.find((x) => x.uk === u)!.reason);
    const top = [...new Set(rs)].map((r) => [r, rs.filter((x) => x === r).length] as const).sort((x, y) => y[1] - x[1])[0];
    return { uk: u, reason: top[1] >= 2 ? top[0] : 'unclear' as const };
  });
  // C-1218-33: a use without a translation counts when 2 agreeing answers name it; two items name the same use when their evidence shares an
  // example or an explanation fragment. The reason is voted apart: when the answers differ, «conflict» (a check of the basis, no generation).
  const items = agree.flatMap((a, ai) => (a.unresolved ?? []).map((x) => ({ ai, x })));
  const parent = items.map((_, i) => i);
  const root = (i: number): number => (parent[i] === i ? i : (parent[i] = root(parent[i])));
  const shares = (p: Evidence, q: Evidence) => p.examples.some((e) => q.examples.map(canon).includes(canon(e))) || p.explanation.some((e) => q.explanation.includes(e));
  items.forEach((u, i) => items.forEach((w, j) => { if (j > i && shares(u.x.evidence, w.x.evidence)) parent[root(j)] = root(i); }));
  const clusters = new Map<number, typeof items>();
  items.forEach((u, i) => clusters.set(root(i), [...(clusters.get(root(i)) ?? []), u]));
  const unresolved = [...clusters.values()].filter((c) => new Set(c.map((u) => u.ai)).size >= 2).map((c) => {
    const reasons = [...new Set(c.map((u) => u.x.reason))];
    const chain = c.some((u, i) => c.some((w, j) => j > i && !shares(u.x.evidence, w.x.evidence)));
    return { linked: (chain ? 'chain' : 'direct') as 'chain' | 'direct', needs_check: chain || reasons.length > 1, evidence: { examples: [...new Set(c.flatMap((u) => u.x.evidence.examples))].sort((a, b) => a - b),
      explanation: [...new Set(c.flatMap((u) => u.x.evidence.explanation))].sort((a, b) => a - b) },
      reason: (reasons.length === 1 ? reasons[0] : 'conflict') as PartitionDecision['unresolved'][number]['reason'] };
  });
  return out('partitioned', unstable, senses, excluded, [...(agree[0].ambiguous ?? [])].sort((a, b) => a - b), unresolved);
}

// C-1218-33 (agreed 18.12 after the check of C-1218-32): what a step A decision allows. A failure to prove a split is NOT a proof that the
// variants are one meaning (ting: «річ, штука, справа» merged by all three answers):
//   one_confirmed     three valid answers, all the same, one meaning with every variant: the variants may be used as variants of one sense
//   split_confirmed   three valid answers, all the same, two meanings or more: each meaning goes on to step B as a candidate only when the
//                     agreeing answers named a Norwegian example for it and no construction; else it stays a candidate (no own example
//                     yet - vekke; a construction - to the expression mechanism)
//   unconfirmed       anything else (2 of 3, uncertain, check_basis, too few answers): the card keeps its current confirmed position; the
//                     variants stay candidates; nothing is decided about synonymy
// An excluded variant is excluded from THIS group of this entry only, never from the lexeme (another entry may show it).
// C-1218-34: the construction of a meaning is checked FIRST, whatever the number of meanings (before: one meaning named a construction by
// all three answers was one_confirmed - ta med). construction_bound = the only meaning of the group lives in a construction: the word sense
// keeps its position, the variants go to the expression mechanism. The routes of a meaning:
//   construction          the answers agree it is a construction and on its name - the expression mechanism
//   construction_unnamed  all say construction, the names differ - the construction is to be named (checked), never a free sense
//   construction_check    some answers say construction - the basis is checked, never a free sense
//   to_step_b             a free meaning with an own example (2 answers name it, no other meaning shares it)
//   example_check         a free meaning whose agreed examples all show another meaning too - the use in the sentence is checked first
//   candidate_no_example  a free meaning with no agreed example of its own (none named, or the answers named different ones)
// The same routes hold when a stored decision is reused: the route is a function of the stored decision, never of a cached state; a
// decision stored without construction_state / example_state (made by older code) proves nothing - construction_check, no step B.
export type GroupState = 'one_confirmed' | 'split_confirmed' | 'construction_bound' | 'unconfirmed';
export type SenseState = 'to_step_b' | 'candidate_no_example' | 'example_check' | 'construction' | 'construction_unnamed' | 'construction_check' | 'candidate';
const constructionRoute = (s: PartitionSense): SenseState | null =>
  s.construction_state === 'named' ? 'construction' : s.construction_state === 'unnamed' ? 'construction_unnamed'
    : s.construction_state === 'free' ? null : 'construction_check';
export function publicationState(votes: PartitionVote[], d: PartitionDecision): { group: GroupState; senses: SenseState[] } {
  const valid = votes.filter((v): v is PartitionAnswer => v !== 'failed' && !v.insufficient);
  const unanimous = votes.length === PARTITION_VOTES && valid.length === PARTITION_VOTES && d.decision === 'partitioned' && !d.unstable && !d.incomplete;
  if (!unanimous) return { group: 'unconfirmed', senses: d.senses.map(() => 'candidate') };
  const routes = d.senses.map(constructionRoute);
  if (d.senses.length === 1 && routes[0]) return { group: 'construction_bound', senses: [routes[0]] };
  if (d.senses.length === 1 && !d.excluded.length && !d.ambiguous.length) return { group: 'one_confirmed', senses: ['candidate'] };
  if (d.senses.length < 2) return { group: 'unconfirmed', senses: d.senses.map(() => 'candidate') };
  return { group: 'split_confirmed', senses: d.senses.map((s, i) => routes[i] ?? (s.example_state === 'own' ? 'to_step_b'
    : s.example_state === 'shared' ? 'example_check' : 'candidate_no_example')) };
}
