// services/serverStars.ts
// D10 16.10.2026 (agreed, step B part 3): the app shows the star rating the
// server computed (public.verification_stars_v1, D10_verification_stars_v1).
// One source of truth: the server. Read only. Ratings are fetched in batches
// and prepared with card data. Missing ratings never use a local star calculation.

import { getCachedCardHelp, loadCardHelp, prefetchCardHelp, invalidateCardHelp, invalidateAllCardHelp, isCardHelpLoading, hasCardHelpFailed, subscribeCardHelp, useCardHelp } from './cardHelp';

export type ServerRatingDetail = {
  version?: string;
  stars?: number;
  kind?: 'word' | 'expression';
  card_pos?: string | null;
  basis?: string | null;              // 'no_evidence' = never checked
  ordbokene?: string;                 // article | article_pos_unknown | other_pos | none
  naob?: string;                      // article | mention | other_pos | none
  lexin?: string;                     // entry | mention | other_pos | none
  wiktionary?: string;                // entry | mention | other_pos | none
  sprakradet?: string;                // mention | none
  note?: string | null;               // no_ordbokene_article
  // C-1114-16 (scale v2): what each source really gave: article | record | learner_entry | mention | other_pos |
  // article_pos_unknown | none
  sources?: Record<string, string>;
  scale?: string;
  // C-1115-08: sources whose fresh check was incomplete; the level shown is the last confirmed one
  fresh_incomplete?: string[] | null;
};

export type ServerRating = { stars: number; rating: ServerRatingDetail };

let version = 0;
subscribeCardHelp(() => { version += 1; });
export async function loadServerRatings(ids: Array<string | null | undefined>, force = false): Promise<void> { await loadCardHelp(ids, force); }
export function prefetchServerRatings(ids: Array<string | null | undefined>): void { prefetchCardHelp(ids); }
export function getCachedServerRating(id?: string | null): ServerRating | null | undefined {
  const help = getCachedCardHelp(id);
  return help === undefined ? undefined : help?.stars != null && help.rating ? { stars: help.stars, rating: help.rating } : null;
}
export const invalidateServerRatings = invalidateCardHelp;
export const invalidateAllServerRatings = invalidateAllCardHelp;
export const isServerRatingLoading = isCardHelpLoading;
export const hasServerRatingFailed = hasCardHelpFailed;
export function useServerRating(id?: string | null): ServerRating | null | undefined {
  const help = useCardHelp(id);
  return help === undefined ? undefined : help?.stars != null && help.rating ? { stars: help.stars, rating: help.rating } : null;
}
export function serverRatingsVersion(): number { return version; }
