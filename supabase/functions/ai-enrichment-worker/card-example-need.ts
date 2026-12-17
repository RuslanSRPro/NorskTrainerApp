// C-1127 card example rule (27.11.2026, agreed with the external review): the enrichment decides "the card has its
// example" by THE SAME rule the card shows it (SQL private.d10_card_example_candidates_v1, read here through
// d10_card_example_state_v1). Before, any translated non-AI example counted - a Lexin pair of another entry (never
// shown: the card stayed without an example) or of unknown sense (shown next to the card's translation unchecked;
// frisk: «здоровий» with «friske grønnsaker - свіжі овочі»). Pure (tests/c1127-card-example-rule.test.mts).
//   own      - the example's sense is the card's (address, Lexin entry, AI example made for the card's translation,
//              manual) ;  checked - no address, but THIS pair was accepted against THIS card translation and sense;
//   refused  - THIS pair was refused for THIS card translation (it stays a good example elsewhere);
//   other    - another sense is established;  unknown - nothing known yet (a candidate for the review).
import { lexinOwnPair, lexinSentenceOrder, pairAccepted } from '../_shared/lexin-example-order.ts';
import { CONTENT_RULES_VERSION } from './translation-review-policy.ts';
export type ExampleState = { basis_value?: string | null; basis_sense_ref?: string | null; id: string; sense_class: 'own' | 'checked' | 'refused' | 'other' | 'unknown'; translated: boolean };
export type ExampleRow = { id: string; source: string | null; example_text: string | null; translation_uk: string | null;
  enrichment_evidence?: any; updated_at?: string | null };
export type ExampleNeed = { usable: boolean; authoritative: boolean; waitForLexinTranslation: boolean;
  candidates: Array<{ id: string; example_nb: string; translation_uk: string; evidence: Record<string, unknown> }> };

export const EXAMPLE_CANDIDATES_MAX = 2;

export function exampleNeed(rows: ExampleRow[], states: ExampleState[], opts: { revalidateAi: boolean; stale: (r: ExampleRow) => boolean;
  translated: (r: ExampleRow) => boolean; norwegian: (r: ExampleRow) => boolean; cardIsWord: boolean; jobId?: string | null }): ExampleNeed {
  const byId = new Map(states.map((s) => [String(s.id), s]));
  const cls = (r: ExampleRow) => byId.get(String(r.id))?.sense_class ?? 'unknown';
  const ai = (r: ExampleRow) => String(r.source ?? '').toLowerCase() === 'ai_fallback';
  const fits = (r: ExampleRow) => cls(r) === 'own' || cls(r) === 'checked';
  // in the audit an earlier AI example does not count as present (it is reviewed again with the translation - G7 /
  // C-1123-35); a dictionary example of the card's sense counts
  // C-1218-03 (D123): Lexin's own pair of an expression counts after its check against the card's translation; the pairs of words
  // are judged by lexin-example-translation-worker. A card without a translation has nothing to compare with.
  const unchecked = (r: ExampleRow) => { const s = byId.get(String(r.id)), v = String(s?.basis_value ?? '').trim();
    // C-1218-05: a pair found fitting under earlier rules is judged again too («checked» without it hid behind the old AI example)
    return String(r.source) === 'lexin' && opts.translated(r) && ((!opts.cardIsWord && cls(r) === 'own' && lexinOwnPair(r)) || cls(r) === 'checked') && !!v &&
      !pairAccepted(r, { uk: v, senseRef: s?.basis_sense_ref ?? null }, CONTENT_RULES_VERSION); };
  const usable = rows.some((r) => !unchecked(r) && (!opts.revalidateAi || !ai(r)) && !opts.stale(r) && opts.translated(r) && fits(r));
  const authoritative = rows.some((r) => !ai(r) && opts.norwegian(r) && fits(r));
  // a Lexin sentence of the card's own sense without its Ukrainian sentence: step 12 (lexin-example-translation-worker,
  // words only) translates exactly that sentence - no AI example is made instead (Lexin first, 13.11)
  // C-1217-11: step 12 already tried and refused this card's sentences - waiting longer left it without a translated example
  const own = rows.filter((r) => String(r.source) === 'lexin' && cls(r) === 'own' && !opts.translated(r) && opts.norwegian(r));
  // C-1217-12: only a decision about the whole card, and of this job: an old refusal says nothing in a new analysis
  const refused = (r: ExampleRow) => r.enrichment_evidence?.ai_translation_rejected?.card_refused === true &&
    (!opts.jobId || r.enrichment_evidence.ai_translation_rejected.job_id === opts.jobId);
  const waitForLexinTranslation = opts.cardIsWord && own.length > 0 && !rows.some((r) => String(r.source) === 'lexin' && refused(r));
  const candidates = rows.filter((r) => !ai(r) && (cls(r) === 'unknown' || unchecked(r)) && opts.translated(r))
    .sort((a, b) => Number(String(b.source) === 'lexin') - Number(String(a.source) === 'lexin') ||
      (String(a.source) === 'lexin' && String(b.source) === 'lexin' ? lexinSentenceOrder(a, b) : 0) ||   // C-1218-05 (D123)
      String(b.updated_at ?? '').localeCompare(String(a.updated_at ?? '')) || String(a.id).localeCompare(String(b.id)))
    .slice(0, EXAMPLE_CANDIDATES_MAX)
    .map((r) => ({ id: String(r.id), example_nb: String(r.example_text ?? '').trim(), translation_uk: String(r.translation_uk ?? '').trim(),
      evidence: (r.enrichment_evidence ?? {}) as Record<string, unknown> }));
  return { usable, authoritative, waitForLexinTranslation, candidates };
}

// The stored decision on one pair for one card translation and sense; the SQL rule trusts it only while the pair
// (Norwegian and Ukrainian sentence) and the card's translation and sense are exactly these.
export function cardSenseCheck(status: 'accepted' | 'refused', basis: { uk: string; senseRef: string | null },
  pair: { example_nb: string; translation_uk: string }, extra: Record<string, unknown> = {}): Record<string, unknown> {
  return { status, card_translation: basis.uk, card_sense_ref: basis.senseRef ?? null, example_nb: pair.example_nb.trim(),
    translation_uk: pair.translation_uk.trim(), checked_at: new Date().toISOString(), ...extra };
}

// A refusal that is no verdict (no answer from the review, a failed call) leaves the pair unchecked.
export function isVerdict(reason: string | null | undefined): boolean {
  if (reason === null) return true;
  const r = String(reason ?? '');
  return !!r && !/REVIEW_MISSING|AI_CALL_FAILED|TIMEOUT|DEFERRED|_FAILED/i.test(r);
}

// C-1127 (external review 27.11, p. 2): the card's old AI example is reviewed together with the card's current
// translation (G7 / C-1123-35) and stays when it fits. Before, only a pair with stored highlights of this version was
// reviewed; an old example without that record (written before the reviews: klippe av, slå seg til, synge på siste
// verset - no evidence at all) was replaced unseen. Now any old pair with both sentences is reviewed; without stored
// highlights it goes with empty ones, and the accepted pair gets its highlights from the existing repair step.
export function oldAiExamplePair(row: any): { example_nb: string; example_translation_ua: string;
  example_highlights_nb: string[]; example_highlights_uk: string[] } | null {
  const nb = String(row?.example_text ?? '').trim();
  const uk = String(row?.translation_uk ?? '').trim();
  if (!nb || !uk) return null;
  const h = row?.enrichment_evidence?.example_highlights;
  const stored = h?.version === 1 && h?.nb?.text === nb && h?.uk?.text === uk &&
    Array.isArray(h?.nb?.fragments) && Array.isArray(h?.uk?.fragments);
  return { example_nb: nb, example_translation_ua: uk,
    example_highlights_nb: stored ? h.nb.fragments.map(String) : [], example_highlights_uk: stored ? h.uk.fragments.map(String) : [] };
}
