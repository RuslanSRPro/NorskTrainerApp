// C-1218-03 (D123): the Lexin sentences of a card - their order, and whether one was already checked for what the card shows now.

/** The order of Lexin itself: entry, pair number, place in the entry. Was: without a pair number (3311 of 3422 sentences) the
 *  random row id decided which two sentences were translated. */
export function lexinSentenceOrder(a: any, b: any): number {
  const key = (e: any) => { const s = e?.enrichment_evidence?.source?.example ?? {};
    const n = (v: unknown, none: number) => v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? none : Number(v);
    return [n(e?.source_entry_id, 0), n(s.index, 0), n(s.sub_id, Number.MAX_SAFE_INTEGER)]; };
  const x = key(a), y = key(b);
  return x[0] - y[0] || x[1] - y[1] || x[2] - y[2] || String(a?.id).localeCompare(String(b?.id));
}

/** A sentence with Lexin's own Ukrainian: it is judged, never rewritten. */
export const lexinOwnPair = (e: any): boolean => /\p{L}/u.test(String(e?.translation_uk ?? '')) && !e?.enrichment_evidence?.ai_translation;

/** The pair was accepted for exactly this translation and sense of the card, under the content rules in force. */
export function pairAccepted(e: any, basis: { uk: string; senseRef: string | null } | null, rules: string): boolean {
  const c = e?.enrichment_evidence?.card_sense_check, t = (v: unknown) => String(v ?? '').trim();
  return !!basis && c?.status === 'accepted' && c.rules === rules && t(c.card_translation) === t(basis.uk) &&
    t(c.card_sense_ref) === t(basis.senseRef) && t(c.example_nb) === t(e.example_text) && t(c.translation_uk) === t(e.translation_uk);
}
