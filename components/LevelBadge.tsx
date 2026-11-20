// C-1119-07 (agreed 19.11.2026): the display level of a card (C-1119-05, private.d10_entity_level_v1) — a small badge
// at the top of a card (A1 ... C2, optionally with "very common" ... "very rare"), the frequency details are in the
// card help (CardHelpContext). No level (not measured yet, second homograph card, "unknown") -> nothing is shown;
// the old fields lexemes.cefr_level / frequency_rank are not read any more.
import { useEffect, useMemo, useState } from 'react';
import { Text, View } from 'react-native';
import { supabase } from '@/services/supabase';

export type EntityLevel = { band: string; zipf?: number | null; homograph_shared?: boolean; check_needed?: boolean };

const BANDS: Record<string, { code: string; color: string; ua: string; en: string; no: string }> = {
  F1: { code: 'A1', color: '#16A34A', ua: 'дуже часто', en: 'very common', no: 'svært vanlig' },
  F2: { code: 'A2', color: '#22C55E', ua: 'часто', en: 'common', no: 'vanlig' },
  F3: { code: 'B1', color: '#2563EB', ua: 'помірно', en: 'fairly common', no: 'ganske vanlig' },
  F4: { code: 'B2', color: '#3B82F6', ua: 'нечасто', en: 'less common', no: 'mindre vanlig' },
  F5: { code: 'C1', color: '#9333EA', ua: 'рідше', en: 'uncommon', no: 'uvanlig' },
  F6: { code: 'C2', color: '#A855F7', ua: 'рідко', en: 'rare', no: 'sjelden' },
  F7: { code: 'C2', color: '#9CA3AF', ua: 'дуже рідко', en: 'very rare', no: 'svært sjelden' },
};

// C-1119-10 (agreed 20.11.2026): the "my level" filter. A1 shows F1, A2 F1-F2, B1 F1-F3, B2 F1-F4, C1 F1-F5, all = no
// filter (C2 = F6-F7 only with "all"). No level (not measured, second homograph, unknown) = 'unknown' (shown last).
export type MyLevel = 'A1' | 'A2' | 'B1' | 'B2' | 'C1' | 'all';
export const MY_LEVELS: MyLevel[] = ['A1', 'A2', 'B1', 'B2', 'C1', 'all'];
const BAND_ORDER: Record<string, number> = { F1: 1, F2: 2, F3: 3, F4: 4, F5: 5, F6: 6, F7: 7 };
const LEVEL_MAX: Record<string, number> = { A1: 1, A2: 2, B1: 3, B2: 4, C1: 5 };
// sort key in a list: A1 (1) ... C2 very rare (7); no level -> 9
export function levelRank(level: EntityLevel | null | undefined): number {
  return (level && !level.homograph_shared ? BAND_ORDER[level.band] : undefined) ?? 9;
}

export function levelState(level: EntityLevel | null | undefined, my: MyLevel): 'in' | 'above' | 'unknown' {
  if (my === 'all') return 'in';
  const order = level && !level.homograph_shared ? BAND_ORDER[level.band] : undefined;
  if (!order) return 'unknown';
  return order <= (LEVEL_MAX[my] ?? 7) ? 'in' : 'above';
}

export function levelInfo(band: string | null | undefined, lang: string) {
  const b = band ? BANDS[band] : undefined;
  if (!b) return null;
  return { code: b.code, color: b.color, word: lang === 'ua' ? b.ua : lang === 'no' ? b.no : b.en };
}

// one request for every id asked in the same moment; answers are kept for the session (a level changes only after
// an analysis); ids without a level are remembered as null
const cache = new Map<string, EntityLevel | null>();
const waiting = new Map<string, Array<(v: EntityLevel | null) => void>>();
let timer: ReturnType<typeof setTimeout> | null = null;
const isUuid = (id?: string | null): id is string => !!id && /^[0-9a-f-]{36}$/i.test(id);

function flush() {
  timer = null;
  const ids = [...waiting.keys()];
  const calls = new Map(waiting);
  waiting.clear();
  for (let i = 0; i < ids.length; i += 400) {
    const part = ids.slice(i, i + 400);
    void supabase.rpc('get_entity_levels_v1', { p_ids: part }).then(({ data, error }) => {
      const map = (!error && data && typeof data === 'object' ? data : {}) as Record<string, EntityLevel>;
      for (const id of part) {
        const value = map[id] ?? null;
        if (!error) cache.set(id, value);
        for (const done of calls.get(id) ?? []) done(value);
      }
    }, () => { for (const id of part) for (const done of calls.get(id) ?? []) done(null); });
  }
}

function loadLevel(id: string): Promise<EntityLevel | null> {
  if (cache.has(id)) return Promise.resolve(cache.get(id) ?? null);
  return new Promise((resolve) => {
    waiting.set(id, [...(waiting.get(id) ?? []), resolve]);
    if (!timer) timer = setTimeout(flush, 30);
  });
}

export function useEntityLevels(ids: Array<string | null | undefined>): Record<string, EntityLevel | null> {
  const key = useMemo(() => [...new Set(ids.filter(isUuid))].sort().join(','), [ids]);
  const [levels, setLevels] = useState<Record<string, EntityLevel | null>>({});
  useEffect(() => {
    let alive = true;
    const list = key ? key.split(',') : [];
    const known: Record<string, EntityLevel | null> = {};
    for (const id of list) if (cache.has(id)) known[id] = cache.get(id) ?? null;
    setLevels(known);
    for (const id of list) {
      if (cache.has(id)) continue;
      void loadLevel(id).then((value) => { if (alive) setLevels((current) => ({ ...current, [id]: value })); });
    }
    return () => { alive = false; };
  }, [key]);
  return levels;
}

// only the code (A1 ... C2) on the card (agreed 20.11.2026: the words "very common" ... are in the card help);
// compact=false adds the word, kept for a place with room
export function LevelBadge({ entityId, level, lang, compact = true }: {
  entityId?: string | null; level?: EntityLevel | null; lang: string; compact?: boolean;
}) {
  const loaded = useEntityLevels(level === undefined ? [entityId] : []);
  const value = level !== undefined ? level : entityId ? loaded[entityId] : null;
  const info = value && !value.homograph_shared ? levelInfo(value.band, lang) : null;
  if (!info) return null;
  return (
    <View style={{ flexDirection: 'row', alignItems: 'center', borderRadius: 8, borderWidth: 1,
      borderColor: `${info.color}40`, backgroundColor: `${info.color}14`, paddingHorizontal: 6, paddingVertical: 2,
      flexShrink: 0 }}>
      {/* never shrinks to nothing in a crowded row (være in the search card, 20.11.2026) */}
      <Text numberOfLines={1} style={{ fontSize: 11, color: info.color }}>
        <Text style={{ fontWeight: '800' }}>{info.code}</Text>
        {compact ? null : <Text style={{ fontWeight: '600' }}>{` · ${info.word}`}</Text>}
      </Text>
    </View>
  );
}
