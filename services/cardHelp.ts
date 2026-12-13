// One stored-data read for a batch of cards. Popups use this prepared snapshot.
import { useEffect, useState } from 'react';
import { supabase } from './supabase';
import { createCardHelpCache } from './cardHelpCache';
import type { DefinitionRow } from './definitionText';
import type { ServerRatingDetail } from './serverStars';
export type HelpContext = {
  translation_help?: Array<{ lang: string; value: string; source: string; step: string | null; provider: string | null; gloss: string | null; entry: string | null; sense: string | null; others: string[] }>;
  last_analysis_at?: string | null;
  analysis?: { started_at: string; kind: string } | null;
  expression_source?: 'NAOB' | 'Ordbøkene' | null;
  expression_sources?: string[] | null;
  alternatives?: Array<{uk?: string; en?: string; definition_nb: string; article_id: number; sense_path?: string}>;
  frequency?: {band: string; band_frequency?: string | null; zipf?: number | null; zipf_by_source?: Record<string,number>;
    adjustments?: string[]; cefr_kelly?: string | null; homograph_shared?: boolean; check_needed?: boolean} | null;
};
export type CardHelp = { stars: number | null; rating: ServerRatingDetail | null; definitionRows: DefinitionRow[]; context: HelpContext | null };
const cache = createCardHelpCache<CardHelp>(async ids => {
  const { data, error } = await supabase.rpc('get_card_help_bundle_v1', { p_ids: ids });
  if (error) throw error;
  const rows = new Map<string, CardHelp>();
  for (const row of (data ?? []) as any[]) {
    if (!ids.includes(row.lexeme_id)) continue;
    const stars = Number(row.stars);
    rows.set(row.lexeme_id, {
      stars: row.stars != null && stars >= 1 && stars <= 5 ? stars : null,
      rating: row.rating ?? null,
      definitionRows: Array.isArray(row.definition_rows) ? row.definition_rows : [],
      context: row.context ?? null,
    });
  }
  return rows;
}, 100);
export const getCachedCardHelp = cache.read;
export const isCardHelpLoading = cache.isLoading;
export const hasCardHelpFailed = cache.isFailed;
export const subscribeCardHelp = cache.subscribe;
export async function loadCardHelp(ids: Array<string | null | undefined>, force = false): Promise<void> { await cache.load(ids, force); }
const queued = new Set<string>();
let timer: ReturnType<typeof setTimeout> | null = null;
export function prefetchCardHelp(ids: Array<string | null | undefined>): void {
  for (const id of ids) if (id && /^[0-9a-f-]{36}$/i.test(id) && cache.read(id) === undefined) queued.add(id);
  if (queued.size && !timer) timer = setTimeout(() => {
    timer = null; const ids = [...queued]; queued.clear(); void cache.load(ids);
  }, 30);
}
export function invalidateCardHelp(ids: Array<string | null | undefined>): void {
  cache.invalidate(ids.filter((id): id is string => !!id)); prefetchCardHelp(ids);
}
export function invalidateAllCardHelp(): void { invalidateCardHelp(cache.keys()); }
export function useCardHelp(id?: string | null): CardHelp | null | undefined {
  const [, tick] = useState(0);
  useEffect(() => {
    const unsubscribe = cache.subscribe(() => tick(x => x + 1));
    // Only fallback for cards outside the normal card API. Opens never invalidate.
    prefetchCardHelp([id]);
    return unsubscribe;
  }, [id]);
  return cache.read(id);
}
