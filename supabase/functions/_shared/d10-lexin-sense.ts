// C-1211-02 (decided 11.12.2026): which homonym card of a lemma + POS a Lexin entry belongs to - decided for ALL the
// homonym cards at once (the same result from whichever card of the group runs it).
//   1 forms, mutually exclusive, checked in this order:
//       fits     - every inflected form of the entry is a form of the card (an exact match is "fits");
//       unknown  - the card has no forms, only the lemma, or only forms the entry has too: missing forms prove nothing,
//                  so a card short of forms never gives its sibling an exclusive right to the entry;
//       excluded - the card has a form the entry does not have.
//   2 one candidate left that fits -> the entry is that card's (as before). Several candidates or an unknown one ->
//     the sense: the entry's Norwegian definition (E-def / N-def) first, its Norwegian examples and idioms as extra
//     evidence, against each candidate card's OWN article explanations (content words; the lemma and its forms do not
//     count). Assigned to the one candidate that shares a word with the definition (else: the one that shares a word
//     with the examples) when it shares at least MIN_EVIDENCE distinct words in all; otherwise not assigned.
//   3 otherwise the entry is not assigned: "ambiguous" (the sources were read, the sense is unclear) or "insufficient"
//     (no definition / no example, or a candidate's article could not be read). Its rows already on a card are kept
//     there with the R9 mark and the cleanup of that card is skipped in this pass (decided 11.12).
// Pure: no network, no database. The calibration (33 pairs, 18 groups, 11.12) is c1211-02-lexin-sense.test.mts.

export type FormOutcome = 'fits' | 'unknown' | 'excluded';
export type SenseCard = { id: string; forms: Set<string>; explanations: string[] | null };   // null: article not read
export type SenseEntry = { id: number; forms: string[]; definition: string; examples: string };
export type EntryDecision = {
  entry: number;
  outcome: 'forms' | 'sense' | 'ambiguous' | 'insufficient' | 'none';
  card: string | null;
  forms: Record<string, FormOutcome>;
  evidence?: Record<string, { definition: string[]; examples: string[] }>;
};
export type CardPlan = { allowed: Set<number>; held: number[]; cleanup: boolean; review: string | null };

export const MIN_EVIDENCE = 2;   // distinct shared words (definition + examples) for a decision by the sense
const norm = (s: string) => s.normalize('NFC').toLocaleLowerCase('nb-NO').trim();

export function formOutcome(entryForms: string[], cardForms: Set<string>, lemma: string): FormOutcome {
  if (entryForms.length > 0 && cardForms.size > 0 && entryForms.every((f) => cardForms.has(f))) return 'fits';
  const within = new Set([...entryForms, norm(lemma)]);
  if ([...cardForms].every((f) => within.has(f))) return 'unknown';
  return 'excluded';
}

const STOP = new Set(('og i av for en et ei som der til på med om det den de å at er var blir ble har hadde fra ved under ' +
  'over eller seg sin sitt sine noe noen man mer mest særlig især ikke også slik så kan skal vil hvor når hva helst etc ' +
  'ofte litt mye veldig slags type form').split(' '));

// an inflected form of the lemma (or of its stem without the final -e) is no evidence of a sense, even when a card's
// form list lacks it (fryse: «fryses» of an example)
const INFLECTION = new Set(['', 'e', 'a', 's', 'r', 't', 'er', 'es', 'et', 'en', 'ene', 'te', 'ta', 'de', 'ede', 'ete', 'ende', 'ar', 'ane']);
function lemmaForm(w: string, lemma: string): boolean {
  const stems = lemma.endsWith('e') && lemma.length > 3 ? [lemma, lemma.slice(0, -1)] : [lemma];
  return stems.some((s) => w.startsWith(s) && INFLECTION.has(w.slice(s.length)));
}
function words(text: string, skip: Set<string>, lemma = ''): Set<string> {
  const out = new Set<string>();
  for (const raw of norm(text).match(/[a-zæøåéèêóòôüä-]+/g) ?? []) {
    const w = raw.replace(/^-+|-+$/g, '');
    if (w.length < 3 || STOP.has(w) || skip.has(w) || (lemma && lemmaForm(w, lemma))) continue;
    out.add(w);
  }
  return out;
}
// the same word: equal, or one stem of 5+ letters with at most 3 letters of ending on either (styring / styringen)
function sameWord(a: string, b: string): boolean {
  if (a === b) return true;
  let n = 0;
  while (n < a.length && n < b.length && a[n] === b[n]) n++;
  return n >= 5 && n >= Math.min(a.length, b.length) - 3;
}
function overlap(a: Set<string>, b: Set<string>): string[] {
  return [...a].filter((x) => [...b].some((y) => sameWord(x, y))).sort();
}

export function assignLexinEntries(lemma: string, entries: SenseEntry[], cards: SenseCard[]): EntryDecision[] {
  const lemmaForms = new Set<string>([norm(lemma)]);
  for (const c of cards) for (const f of c.forms) lemmaForms.add(f);
  for (const e of entries) for (const f of e.forms) lemmaForms.add(f);
  const L = norm(lemma);
  return entries.map((e) => {
    const forms: Record<string, FormOutcome> = {};
    for (const c of cards) forms[c.id] = formOutcome(e.forms, c.forms, lemma);
    const cand = cards.filter((c) => forms[c.id] !== 'excluded');
    const base = { entry: e.id, forms };
    if (cand.length === 0) return { ...base, outcome: 'none', card: null };
    if (cand.length === 1 && forms[cand[0].id] === 'fits') return { ...base, outcome: 'forms', card: cand[0].id };
    const def = words(e.definition, lemmaForms, L);
    const ex = words(e.examples, lemmaForms, L);
    if ((def.size === 0 && ex.size === 0) || cand.some((c) => c.explanations === null)) {
      return { ...base, outcome: 'insufficient', card: null };
    }
    const evidence: Record<string, { definition: string[]; examples: string[] }> = {};
    for (const c of cand) {
      const own = words((c.explanations ?? []).join(' ; '), lemmaForms, L);
      evidence[c.id] = { definition: overlap(def, own), examples: overlap(ex, own) };
    }
    // decisive: the definition first - exactly one candidate shares a word with it (then the other candidates' words
    // from the examples do not count), else exactly one candidate shares any word with the examples; and that card has
    // at least MIN_EVIDENCE distinct shared words. One shared word is not enough (fryse: «kald» of «gjøre mat like kald
    // som is» also stands in the cold-feeling sense of the other article)
    const shared = (c: SenseCard) => new Set([...evidence[c.id].definition, ...evidence[c.id].examples]).size;
    const byDef = cand.filter((c) => evidence[c.id].definition.length > 0);
    const byAny = cand.filter((c) => shared(c) > 0);
    const pick = byDef.length === 1 ? byDef[0] : byDef.length === 0 && byAny.length === 1 ? byAny[0] : null;
    if (pick && shared(pick) >= MIN_EVIDENCE) return { ...base, outcome: 'sense', card: pick.id, evidence };
    return { ...base, outcome: 'ambiguous', card: null, evidence };
  });
}

// What one card does with the decisions: the entries it takes, the entries it holds (ambiguous / insufficient while the
// card is a candidate - its rows stay, nothing new is written for them), whether its stale Lexin rows may be cleaned up
// (only when nothing is held) and its R9 mark.
export function cardLexinPlan(decisions: EntryDecision[], cardId: string): CardPlan {
  const allowed = new Set(decisions.filter((d) => d.card === cardId && (d.outcome === 'forms' || d.outcome === 'sense')).map((d) => d.entry));
  const heldDecisions = decisions.filter((d) => (d.outcome === 'ambiguous' || d.outcome === 'insufficient') && d.forms[cardId] !== 'excluded');
  const review = heldDecisions.some((d) => d.outcome === 'ambiguous') ? 'lexin_r9_sense_ambiguous'
    : heldDecisions.length ? 'lexin_r9_data_insufficient'
    : allowed.size === 0 && decisions.length > 0 ? 'lexin_r9_no_entry_fits' : null;
  return { allowed, held: heldDecisions.map((d) => d.entry), cleanup: heldDecisions.length === 0, review };
}
