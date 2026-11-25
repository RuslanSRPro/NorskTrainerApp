// C-1123-30 (25.11.2026): an item whose card's part of speech the fresh check of this job did not confirm
// (C-1113-18 grey path: result_summary.card_pos_not_confirmed / card_action = pos_not_confirmed).
export const POS_UNCONFIRMED_SKIPPED = 'pos_unconfirmed_skipped';
export function isPosUnconfirmedItem(summary: unknown): boolean {
  const s = summary as Record<string, unknown> | null | undefined;
  return s?.card_pos_not_confirmed === true || s?.card_pos_not_confirmed === 'true' || s?.card_action === 'pos_not_confirmed';
}
