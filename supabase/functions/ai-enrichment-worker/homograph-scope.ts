// C-1117-26 (agreed 17.11.2026, R8/R9): two cards of one spelling and part of speech (bok "book" / bok II "beech") are
// different lexeme_id. A Lexin entry becomes a source of a card only when it is bound to THAT lexeme_id: the Lexin
// worker writes a card's own rows only for the entries whose forms fit the card (R9); an entry it could not bind to one
// card (same forms) is bound to none. Kept apart from index.ts so it can be tested without Deno.
import { naobOwnText } from '../_shared/naob-own-text.ts';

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
  const own = naobOwnText(binding.definition);   // C-1216-10: «jf. X» alone is no explanation
  if (!own) throw new Error(`NAOB_BOUND_ARTICLE_WITHOUT_DEFINITION ${binding.slug}`);
  return `NAOB ${binding.slug} (${lemma}, ${pos}): ${own}`;
}

// C-1119-11 (agreed 20.11.2026, synthetic check W25): a FAILED read of the card's NAOB binding is not "no binding".
// Before, an RPC error gave null, was cached for the run, and the worker went on to the general NAOB search - a card
// with several NAOB articles could get ANOTHER article in the AI context. Now the error is thrown (nothing cached); the
// words "temporarily unavailable" make job-enrichment-batch-worker retry the item (isResidueRetryable).
export const NAOB_BINDING_READ_FAILED = 'NAOB_BINDING_READ_FAILED';
export function naobBindingFromRpc(data: unknown, error: unknown): { slug: string; definition: string | null } | null {
  if (error) {
    const detail = error instanceof Error ? error.message : typeof error === 'object' ? JSON.stringify(error) : String(error);
    throw new Error(`${NAOB_BINDING_READ_FAILED} (temporarily unavailable, retry): ${detail}`.slice(0, 500));
  }
  const row = Array.isArray(data) ? data[0] as { slug?: unknown; definition?: unknown } | undefined : undefined;
  return row?.slug ? { slug: String(row.slug), definition: row.definition == null ? null : String(row.definition) } : null;
}
