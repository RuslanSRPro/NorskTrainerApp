// D10 16.11.2026 (C-1116-15, agreed): how a Lexin lemma is compared with a card lemma.
// Two Lexin conventions the comparison did not know (check of 404 word cards without an exact Lexin entry,
// Check-LexinLemmaMarkers_v1: 216 of them were in Lexin):
//   "~"   - a service mark inside the lemma (bade~kar, tradi~sjonell, fag~brev): removed for the comparison only;
//           the Lexin spelling itself is kept wherever it is stored or shown;
//   N-lem - newer entries carry their lemma as N-lem (with N-kat, N-def, N-eks...), older ones as E-lem.
// No imports: used by the verification adapter and the Lexin worker.

export function isLexinLemmaType(type: unknown): boolean {
  return type === 'E-lem' || type === 'N-lem';
}

// lower case, single spaces, without "~" and without the infinitive marker "å "
export function lexinLemmaKey(text: unknown): string {
  return String(text ?? '').normalize('NFC').toLowerCase().replace(/~/g, '').replace(/\s+/g, ' ').trim()
    .replace(/^å\s+/, '');
}
