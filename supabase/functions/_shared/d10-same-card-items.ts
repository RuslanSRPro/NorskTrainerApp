// supabase/functions/_shared/d10-same-card-items.ts
// C-1123-34 (25.11.2026): one AI pass per card per analysis. A job can hold two items of the same card (a duplicate
// redirected to its main card, a word and its form in one text). Only the primary item of the card (SQL
// d10_same_card_primary_items_v1: the first item the chain would process itself) goes to the AI; another item of the
// same card is recorded done / same_card_other_item. Without an answer for an item it stays primary (fail open: work
// is never dropped, at worst the old double pass).

export const SAME_CARD_OTHER_ITEM = 'same_card_other_item';

export function splitSameCardItems<T extends { id: string }>(items: T[], primaryOf: Map<string, string>):
  { primary: T[]; twins: T[] } {
  const primary: T[] = [];
  const twins: T[] = [];
  for (const item of items) {
    const head = primaryOf.get(item.id) ?? item.id;
    (head === item.id ? primary : twins).push(item);
  }
  return { primary, twins };
}
