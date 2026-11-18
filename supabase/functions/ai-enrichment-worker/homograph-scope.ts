// C-1117-26 (agreed 17.11.2026, R8/R9): two cards of one spelling and part of speech (bok "book" / bok II "beech") are
// different lexeme_id. A Lexin entry becomes a source of a card only when it is bound to THAT lexeme_id: the Lexin
// worker writes a card's own rows only for the entries whose forms fit the card (R9); an entry it could not bind to one
// card (same forms) is bound to none. Kept apart from index.ts so it can be tested without Deno.

// own = the Lexin entry ids of the card's own rows; null = the card has no homograph card (no filter, as before)
export function ownLexinEntries<T extends { entry_id?: unknown }>(entries: T[], own: Set<string> | null): T[] {
  if (!own) return entries;
  return entries.filter((e) => e.entry_id != null && own.has(String(e.entry_id)));
}

// A card with a NAOB binding can use only that article. A binding without its
// own definition must stop the fallback before it can inspect neighbouring articles.
export function boundNaobSource(binding: { slug: string; definition: string | null } | null | undefined,
  lemma: string, pos: string | null): string | null {
  if (!binding?.slug) return null;
  if (!binding.definition?.trim()) throw new Error(`NAOB_BOUND_ARTICLE_WITHOUT_DEFINITION ${binding.slug}`);
  return `NAOB ${binding.slug} (${lemma}, ${pos}): ${binding.definition}`;
}
