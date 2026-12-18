// supabase/functions/_shared/sense-candidates.ts
// C-1218-24 (D124-a2, first part; decided 18.12.2026 after the Lexin experiment C-1218-23), corrected by C-1218-25 and C-1218-26
// after two independent checks: what the code decides about a candidate for a second sense BEFORE the model is asked, how three
// answers of the model become one decision, and when an earlier decision is reused instead of paying again. Pure functions; the
// worker wires them in the next part (a2.2).
//   gate     - in this order, so that no early decision skips a required check (C-1218-26):
//              1 belonging: the source of both entries (unknown -> wait), the part of speech of the card and of both entries
//                (missing -> wait; the candidate of another part of speech -> another card; the current entry of another part of
//                speech -> check_basis), for a noun the gender of both (missing -> wait; neuter against m/f -> check_basis, C-1218-29: no proof
//                either way, kurs en/et or variants), homograph numbers of one known source (different -> another card);
//              2 the data: a cut or service-only translation, or no explanation and no example (and no other proven basis) ->
//                insufficient;
//              3 duplicates: a listed aspect pair covering both entries -> the same sense (the same Ukrainian words only mark the
//                display, C-1218-30: the reviewer judges them); a pair
//                covering only the candidate -> «covered»: no extra position, but no proof that the two entries are one sense.
//   votes    - three answers. A technical failure is no vote. A vote for another binding or for insufficient data is a claim about
//              the basis -> check_basis, never outvoted. A decision needs two agreeing answers: 3 of 3 -> decided; 2 of 3 with a
//              third answer -> decided, unstable (a semantic doubt); 2 with a failure -> decided, incomplete (a technical one);
//              one answer only -> too_few; independent + same + failure -> uncertain; no answer -> failed.
//   collect  - a state stored with the task (key, answers, rounds, failures): answers count only for the same key; one round of
//              three and one retry round of the missing ones over the whole life of the key, across restarts of the worker;
//              after that the key is exhausted and nothing is paid until its data or rules change.
//   reuse    - the key is the review input (reviewInput) with only spaces collapsed: case, order and every variant stay as the
//              dictionary gives them, and the model gets the same original text. independent / same / uncertain are about the
//              pair and hold after the entries change places; check_basis is about one entry and keeps its direction;
//              too_few / failed are never final.
// A decision «independent» is about the candidate ENTRY: it never approves every translation of a mixed entry (rive: «рвати» and
// «терти» in one entry). Which translation the sense shows is decided with its own example (a2.2).

export type SenseEntry = {
  source?: string | null; entry_id?: string | null; homograph?: number | null; pos?: string | null; gender?: string | null;
  gender_basis?: string | null;   // C-1218-30: article = the complete set; definite_form = one attested gender
  translations_uk: string[]; translations_en?: string[]; explanation_uk?: string | null; examples?: string[];
};
// card_pos is required; a missing value (null) is a reason to wait, never a reason to skip a check
export type ReviewContext = { rules: string; lemma: string; card_pos: string | null; otherBasis?: { key: string; text?: string | null } | null };
export type GateResult =
  | { decision: 'classify'; display?: 'same_words' }
  | { decision: 'wait'; reason: 'morphology_missing' | 'source_missing' }
  | { decision: 'check_basis'; reason: 'gender_differs' | 'current_pos_differs' }
  | { decision: 'insufficient'; reason: 'no_evidence' | 'broken_translation' }
  | { decision: 'other_binding'; reason: 'homograph' | 'pos' }
  | { decision: 'same'; reason: 'aspect_pair' }
  | { decision: 'covered'; reason: 'aspect_pair' };
export type AspectPair = { variant: string; preferred_variant: string };

const norm = (s: unknown) => String(s ?? '').replace(/\s+/g, ' ').trim().toLowerCase();
const list = (xs: unknown[] | undefined) => [...new Set((xs ?? []).map(norm).filter(Boolean))].sort();
const words = (e: SenseEntry) => list(e.translations_uk);
const genders = (g: string | null | undefined) => list(String(g ?? '').split(/[\/,\s]+/));
// a translation that is no translation, by proof only: the service marks of the dictionary text (^word^, «див.», «протилежне до»,
// «як прислівник») or a phrase that ends with a preposition. No guess by length or by ending: «мати змогу» is a translation;
// a cut phrase the code cannot prove («приймати вертикальне») is caught by no_evidence when the entry has nothing else
// (stå, C-1218-23), otherwise it goes to the model and its vote «insufficient» stops it.
const SERVICE = /\^|^див\.|протилежне до|^як прислівник/;
const TRAILING_PREPOSITION = /\s(в|у|на|до|з|із|зі|по|про|для|від|за|під|над|між|через)$/;
export function brokenTranslation(t: string): boolean {
  const s = norm(t);
  return !s || SERVICE.test(s) || TRAILING_PREPOSITION.test(s);
}

export function gateCandidate(current: SenseEntry, candidate: SenseEntry, opts: { context: ReviewContext; aspectPairs?: AspectPair[] }): GateResult {
  const cand = words(candidate), cur = words(current), ctx = opts.context;
  // 1 belonging of the candidate entry to this card - before anything that could join or drop it
  if (!norm(current.source) || !norm(candidate.source)) return { decision: 'wait', reason: 'source_missing' };
  const cardPos = norm(ctx.card_pos), posA = norm(current.pos), posB = norm(candidate.pos);
  if (!cardPos || !posA || !posB) return { decision: 'wait', reason: 'morphology_missing' };
  if (posB !== cardPos) return { decision: 'other_binding', reason: 'pos' };
  if (posA !== cardPos) return { decision: 'check_basis', reason: 'current_pos_differs' };
  if (cardPos === 'noun') {
    const g1 = genders(current.gender), g2 = genders(candidate.gender);
    if (!g1.length || !g2.length) return { decision: 'wait', reason: 'morphology_missing' };
    // C-1218-29: only neuter against common gender (m / f) is a conflict. Masculine and feminine are variants of one Bokmål noun
    // («boken» / «boka»), and a definite form proves one attested gender, not the whole set.
    const common = (gs: string[]) => gs.some((g) => g === 'm' || g === 'f'), neuter = (gs: string[]) => gs.includes('n');
    const conflict = !g1.some((g) => g2.includes(g)) && ((neuter(g1) && !common(g1) && common(g2) && !neuter(g2)) || (neuter(g2) && !common(g2) && common(g1) && !neuter(g1)));
    if (conflict) return { decision: 'check_basis', reason: 'gender_differs' };
  }
  if (norm(current.source) === norm(candidate.source) && current.homograph != null && candidate.homograph != null
    && current.homograph !== candidate.homograph) return { decision: 'other_binding', reason: 'homograph' };
  // 2 the data of the candidate
  if (!cand.length || cand.every(brokenTranslation)) return { decision: 'insufficient', reason: 'broken_translation' };
  const evidence = !!norm(candidate.explanation_uk) || (candidate.examples ?? []).some((x) => !!norm(x));
  if (!evidence && !ctx.otherBasis) return { decision: 'insufficient', reason: 'no_evidence' };
  // 3 duplicates
  // C-1218-30: the same Ukrainian words are no proof of one sense (rå: «сирий» for raw food and for damp air). The code only marks
  // that the screen would show the same word (a display question for D124-c); whether the senses are one is the reviewer's to judge.
  if (cand.every((w) => cur.includes(w)) && cur.every((w) => cand.includes(w))) return { decision: 'classify', display: 'same_words' };
  const pairs = (opts.aspectPairs ?? []).map((p) => [norm(p.variant), norm(p.preferred_variant)]);
  const partnerIn = (side: string[]) => (w: string) => side.includes(w) || pairs.some(([a, b]) => (a === w && side.includes(b)) || (b === w && side.includes(a)));
  if (cand.every(partnerIn(cur)) && !cand.every((w) => cur.includes(w))) {
    return cur.every(partnerIn(cand)) ? { decision: 'same', reason: 'aspect_pair' } : { decision: 'covered', reason: 'aspect_pair' };
  }
  return { decision: 'classify' };
}

export type Vote = 'independent' | 'same' | 'other_binding' | 'insufficient' | 'failed';
export type VotesDecision = {
  decision: 'independent' | 'same' | 'check_basis' | 'uncertain' | 'too_few' | 'failed';
  unstable: boolean; incomplete: boolean; missing: number; votes: Vote[];
};
export const VOTES_NEEDED = 3;
export function votesDecision(votes: Vote[]): VotesDecision {
  const real = votes.filter((v) => v !== 'failed');
  const missing = Math.max(0, VOTES_NEEDED - real.length), incomplete = missing > 0;
  const out = (decision: VotesDecision['decision'], unstable: boolean): VotesDecision => ({ decision, unstable, incomplete, missing, votes });
  if (!real.length) return out('failed', false);
  // a vote for another binding or for insufficient data is a claim about the basis: it is checked, never outvoted
  if (real.some((v) => v === 'other_binding' || v === 'insufficient')) return out('check_basis', new Set(real).size > 1);
  const count = (v: Vote) => real.filter((x) => x === v).length;
  const top = (['independent', 'same'] as const).find((v) => count(v) >= 2);
  if (top) return out(top, count(top) !== real.length);
  return real.length < 2 ? out('too_few', false) : out('uncertain', true);
}

// The voting state kept with the task. Answers count only for the key they were given under; the rounds are counted over the
// whole life of the key (a restart of the worker continues them); a third round is never paid.
export type VoteState = { key: string; votes: Vote[]; rounds: number; failures: string[] };
export const VOTE_ROUNDS = 2; // one round of three + one retry round of the missing ones
export async function collectVotes(state: VoteState | null | undefined, key: string, judge: () => Promise<Vote>):
  Promise<{ state: VoteState; calls: number; exhausted: boolean; decision: VotesDecision }> {
  const same = !!state && state.key === key;
  const got: Vote[] = same ? state!.votes.filter((v) => v !== 'failed').slice(0, VOTES_NEEDED) : [];
  let rounds = same ? state!.rounds : 0, calls = 0;
  const failures = same ? [...state!.failures] : [];
  while (rounds < VOTE_ROUNDS && got.length < VOTES_NEEDED) {
    const need = VOTES_NEEDED - got.length; calls += need; rounds++;
    const answers = await Promise.all(Array.from({ length: need }, () => judge().then((v) => ({ v, why: 'answer failed' }),
      (e) => ({ v: 'failed' as Vote, why: String(e?.message ?? e).slice(0, 200) }))));
    for (const a of answers) if (a.v === 'failed') failures.push(a.why); else got.push(a.v);
  }
  const votes: Vote[] = [...got, ...Array(VOTES_NEEDED - got.length).fill('failed')];
  const decision = votesDecision(votes);
  return { state: { key, votes, rounds, failures: failures.slice(-10) }, calls, exhausted: rounds >= VOTE_ROUNDS && got.length < VOTES_NEEDED, decision };
}

// The original text of the dictionary, in its order: the prompt is built from it (a2.2). Only absent values become null / [].
const entryInput = (x: SenseEntry) => ({
  source: x.source ?? null, entry_id: x.entry_id ?? null, homograph: x.homograph ?? null, pos: x.pos ?? null, gender: x.gender ?? null,
  gender_basis: x.gender_basis ?? null,
  uk: [...(x.translations_uk ?? [])], en: [...(x.translations_en ?? [])], explanation: x.explanation_uk ?? null, examples: [...(x.examples ?? [])],
});
// What the reviewer is given about the pair, as the dictionary gives it.
export function reviewInput(ctx: ReviewContext, current: SenseEntry, candidate: SenseEntry) {
  return {
    rules: ctx.rules, lemma: ctx.lemma, card_pos: ctx.card_pos ?? null,
    basis: ctx.otherBasis ? { key: ctx.otherBasis.key, text: ctx.otherBasis.text ?? null } : null,
    current: entryInput(current), candidate: entryInput(candidate),
  };
}
// The technical form of the key: only runs of spaces and the spaces at the ends are no change; case and order are kept.
const keyForm = (v: unknown): unknown => typeof v === 'string' ? v.replace(/\s+/g, ' ').trim()
  : Array.isArray(v) ? v.map(keyForm) : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, keyForm(x)])) : v;
export type DecisionKeys = { pair: string; directed: string };
export function decisionKeys(ctx: ReviewContext, current: SenseEntry, candidate: SenseEntry): DecisionKeys {
  const r = keyForm(reviewInput(ctx, current, candidate)) as ReturnType<typeof reviewInput>;
  const { current: a, candidate: b, ...common } = r;
  return { directed: JSON.stringify(r), pair: JSON.stringify({ ...common, senses: [JSON.stringify(a), JSON.stringify(b)].sort() }) };
}
const SYMMETRIC = ['independent', 'same', 'uncertain'];
export function reusable(stored: (DecisionKeys & { decision: string }) | null | undefined, keys: DecisionKeys): boolean {
  if (!stored || stored.pair !== keys.pair) return false;
  if (SYMMETRIC.includes(stored.decision)) return true;
  return stored.decision === 'check_basis' && stored.directed === keys.directed;
}
