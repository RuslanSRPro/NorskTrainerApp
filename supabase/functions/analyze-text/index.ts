// supabase/functions/analyze-text/index.ts

import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { withSupabase } from '@supabase/server';
import {
  normalize,
  normalizeExpression,
  tokenize,
} from '../_shared/nlp/normalize.ts';
import { expandExpressionVariants, hasSpellingVariants } from '../_shared/expression-variants.ts';
import {
  planItems,
  sentenceEndTokens,
  type ExpressionRow,
  type PlannedItem,
  type SurfaceFormContext,
  type SurfaceResolution,
  type VerbMaps,
} from './grammar-parser.ts';
import { generateExpressionCandidates, wordListEntryItems } from './candidate-generator.ts';
import { usageContextOf } from '../_shared/usage-context.ts';
import { resolveExpressions } from './expression-resolver.ts';
import { resolveCandidatesAgainstCatalog } from './candidate-catalog-bridge.ts';
import {
  needsNeighbours,
  neighbourPos,
  normalizeSurface,
  selectByContext,
  type SurfaceCandidateV2,
} from './surface-resolver-v2.ts';
// D10 27.10.2026 (agreed): "surface as lemma" probe, see the shared module.
import {
  planSurfaceLemmaProbes,
  SURFACE_PROBE_STAGE,
  SURFACE_PROBE_STRATEGY,
} from '../_shared/d10-surface-probe.ts';
// D10 07.11.2026 (agreed, D10_analysis_skip_since_v1): skip cards fully
// processed by a text analysis since the configured date.
import { collectSkipIds, skippedWords, splitSkipped } from '../_shared/d10-analysis-skip.ts';

declare const EdgeRuntime: {
  waitUntil(promise: Promise<unknown>): void;
};

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const SUPABASE_SERVICE_ROLE_KEY =
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;

const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

const SOURCES = ['NAOB', 'Ordbokene', 'Lexin', 'Språkrådet', 'Wiktionary'];

const INGESTION_VERSION =
  'ts_expression_aware_ingestion_v17_paginated_loads';

const MAX_360_CANDIDATES_PER_ROOT = 70;
// C-1114-01: the 360 network at intake (all catalog expressions of a verb's root_lemma, up to 70) — off
const LEXEME360_NETWORK_AT_INTAKE = false;

// ФИКС (22.08.2026, найдено на живых данных: job'ы 365ff40a/af0928d9/
// 4990d144, слова avtalt tid/bestemme seg for noe/si i fra om noe получили
// expression_id, которого НЕТ в expression_catalog):
//
// loadExpressions() строит словарь из 3 источников по порядку (trusted_
// expressions_v1 → expression_catalog → legacy lexemes(pos='expression')),
// с правилом "первый найденный ключ побеждает" (if !dict.has(key)).
// Источники 2 и 3 читались через голый .select() БЕЗ .range()/пагинации —
// PostgREST молча обрезает такой ответ до дефолтного лимита (обычно 1000
// строк). На момент находки expression_catalog(lexeme_id NOT NULL) = 1743
// строки, legacy lexemes(pos='expression') = 1783 строки — ОБЕ таблицы
// превышали лимит одновременно. Для лемм, не попавших в обрезанную тысячу
// источника 2 (implicit sort order, непредсказуемо какие именно), ключ
// либо оставался полностью свободным (если совпадающей legacy-записи тоже
// не было в своей обрезанной тысяче), либо заполнялся УСТАРЕВШИМ id из
// источника 3 — оба исхода дают "осиротевший"/неверный expression_id,
// который потом проваливает exists-проверку в
// promote_verification_results_for_job() и item навсегда виснет на
// current_stage='source_checks', несмотря на успешную верификацию.
//
// Также проверен и запатчен loadVerbMaps() (verb_forms, 404 строк на
// момент фикса — пока безопасно, но растёт с каждой сессией обогащения
// словаря и рано или поздно пересечёт тот же лимит тем же самым молчаливым
// образом — "тикающая бомба", патчится превентивно, не дожидаясь, пока
// реально проявится) и trusted_expressions_v1 (12 строк, тоже пагинирован
// для консистентности, хотя риск там минимальный).
//
// fetchAllRows() — универсальный хелпер: гоняет .range()-цикл страницами
// по PAGE_SIZE, пока очередная страница не вернёт меньше строк, чем сам
// размер страницы (это и есть сигнал "это была последняя страница").
// Работает независимо от того, насколько вырастет любая из этих таблиц
// в будущем — в отличие от простого поднятия лимита PostgREST, которое
// лишь отодвигает тот же порог на новое (тоже конечное) число.
const PAGINATION_PAGE_SIZE = 1000;

async function fetchAllRows<T = any>(
  queryFactory: (from: number, to: number) => PromiseLike<{ data: T[] | null; error: any }>,
  pageSize = PAGINATION_PAGE_SIZE,
): Promise<T[]> {
  const results: T[] = [];
  let from = 0;

  while (true) {
    const to = from + pageSize - 1;
    const { data, error } = await queryFactory(from, to);

    if (error) throw error;

    const rows = data ?? [];
    results.push(...rows);

    if (rows.length < pageSize) break;
    from += pageSize;
  }

  return results;
}

// Audit is the current ingestion contract. The future read route must never
// enter this job-writing pipeline before a user confirms persistence.

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
};

type Lexeme360CandidateRow = {
  id: string;
  lemma: string;
  root_lemma: string;
  lexeme_id: string | null;
  expression_subtype: string | null;
  verification_status: string | null;
  verification: string | null; // ДОБАВЛЕНО
};

function normalizeRootLemma(value: unknown): string {
  return normalizeExpression(String(value ?? ''))
    .replace(/^å\s+/i, '')
    .trim();
}

// C-1117-13 (17.11.2026, update of this note): this list only marks root candidates in the text plan; the 360 family
// itself is built by the database. Since C-1117-11 a NOUN root gets its family in stage 2 too: an expression with an
// own explanation whose semantic core is the noun and that is not a proverb (checked by the expression classifier).
// The note below describes the earlier verb-only rule.
// ФИКС: root-кандидатом для Lexeme360 может быть ТОЛЬКО verb или expression.
// Lexeme360 по дизайну — про семейства "глагол + частица/предлог/возвратное
// местоимение меняет значение" (ta → ta opp, ta seg av, ...), а не про
// произвольные части речи.
//
// Раньше здесь были разрешены noun/adjective/adverb через .includes(),
// что дало два самостоятельных бага:
//   1) "pronoun".includes("noun") === true — местоимения (jeg, meg)
//      проходили фильтр, хотя pronoun не было в списке разрешённых вообще.
//   2) "adverb".includes("verb") === true — то же самое для adverb.
// Оба — следствие substring-проверки вместо точного сравнения.
//
// Кроме того, разрешение noun как root тянуло в карусель пословицы/устойчивые
// словосочетания типа "brent barn skyr ilden", "Israels barn" — это не
// meaning-shift конструкции глагольного типа, а отдельная категория
// (proverbs/fixed noun phrases), которую Lexeme360 не должен показывать.
// Ограничение до verb+expression устраняет это как побочный эффект, без
// необходимости отдельно фильтровать по expression_subtype здесь.
const LEXEME360_ROOT_ALLOWED_POS = new Set(['verb', 'expression']);

function isLexicalRootCandidate(pos: string | null | undefined): boolean {
  const safePos = String(pos ?? '').toLowerCase().trim();
  return LEXEME360_ROOT_ALLOWED_POS.has(safePos);
}

function getExpressionRootFor360(item: PlannedItem): string {
  const anyItem = item as any;

  const explicitRoot = normalizeRootLemma(
    anyItem.root_lemma ||
      anyItem.rootLemma ||
      anyItem.base_lemma ||
      item.network_root_lemma,
  );

  if (explicitRoot) return explicitRoot;

  const lemma = normalizeRootLemma(
    item.resolved?.lemma || item.normalized_lemma || item.normalized_input,
  );

  if (!lemma) return '';

  if (item.match_type === 'expression' && lemma.includes(' ')) {
    return normalizeRootLemma(lemma.split(/\s+/)[0]);
  }

  return lemma;
}

function collectRootLemmasFor360(items: PlannedItem[]): string[] {
  const roots = new Set<string>();

  for (const item of items) {
    const root = getExpressionRootFor360(item);

    console.log('[LEXEME360 INPUT]', {
      surface: item.surface_form,
      normalized: item.normalized_input,
      lemma: item.normalized_lemma,
      resolved_lemma: item.resolved?.lemma ?? null,
      root_lemma_for_360: root,
      lexeme_id: item.resolved?.lexeme_id ?? null,
      expression_id: item.expression_id ?? null,
      pos: item.resolved?.pos ?? item.pos,
      match_type: item.match_type,
      expression_subtype: item.expression_subtype ?? null,
      verification_status: (item as any).verification_status ?? null,
      match_strategy: item.match_strategy ?? null,
    });

    if (!root) continue;
    if (!isLexicalRootCandidate(item.resolved?.pos ?? item.pos)) continue;

    roots.add(root);
  }

  console.log('[LEXEME360 ROOTS]', [...roots]);

  return [...roots];
}

async function loadExpressions(): Promise<Map<string, ExpressionRow>> {
  const dict = new Map<string, ExpressionRow>();

  function addExpression(row: {
    id?: string | null;
    lemma?: string | null;
    display_form?: string | null;
    normalized_key?: string | null;
    pos?: string | null;
    expression_subtype?: string | null;
    legacy_lexeme_id?: string;
  }) {
    const rawKey =
      row.normalized_key ||
      row.lemma ||
      row.display_form ||
      '';

    const key = normalizeExpression(rawKey);

    if (!key) return;
    // Ukrainian letters in the key: a translation, not a Norwegian expression (spellings with alternatives
    // are expanded below, C-1123-31).
    if (/[гґ]/i.test(key)) return;

    const tokenLen = tokenize(key).length;
    if (tokenLen < 2) return;

    const item: ExpressionRow = {
      id: String(row.id ?? ''),
      lemma: row.lemma || key,
      display_form: row.display_form || row.lemma || key,
      normalized_key: key,
      pos: 'expression',
      expression_subtype: row.expression_subtype ?? null,
      token_len: tokenLen,
      legacy_lexeme_id: row.legacy_lexeme_id,
    };

    if (!item.id) return;

    // C-1123-31: the entry's own text travels with every match (normalized_lemma of the item, the query of the
    // source checks): "[få|ha] fram", not the search key with its brackets stripped ("få|ha fram", found nowhere)
    const notation = String(row.lemma || '').toLowerCase().trim().replace(/^å\s+/, '');
    if (/[\[(]/.test(notation) || hasSpellingVariants(notation)) item.normalized_key = notation;

    putKey(key, item);

    // C-1123-31: one dictionary entry with several spellings ("[være|bli] skilt", "gå (under) seil",
    // "kikke/se på"): every spelling leads to the same card. They are added after all main keys, so a short
    // spelling never takes the place of another expression's own key.
    const source = String(row.lemma || row.display_form || rawKey);
    if (/[\[(\/]/.test(source)) {
      for (const variant of expandExpressionVariants(source, { slash: true, edgeOptional: 'both' })) {
        const variantKey = normalizeExpression(variant);
        if (variantKey && variantKey !== key && tokenize(variantKey).length >= 2) {
          pendingVariantKeys.push([variantKey, { ...item, token_len: tokenize(variantKey).length }]);
        }
      }
    }
  }

  const pendingVariantKeys: Array<[string, ExpressionRow]> = [];

  function putKey(key: string, item: ExpressionRow) {
    if (!dict.has(key)) {
      dict.set(key, item);
    }

    // Reflexive variants:
    // glede seg til -> glede meg til / glede deg til / glede oss til / glede dere til
    if (key.includes('seg')) {
      for (const pron of ['meg', 'deg', 'oss', 'dere']) {
        const variant = key.replace(/\bseg\b/g, pron);

        if (variant !== key && !dict.has(variant)) {
          dict.set(variant, {
            ...item,
            // an entry with alternatives keeps its own text (C-1123-31)
            normalized_key: item.normalized_key === key ? variant : item.normalized_key,
          });
        }
      }
    }
  }

  // 1. Trusted expressions.
  // ФИКС (22.08.2026): пагинировано через fetchAllRows() — риск здесь
  // минимальный (12 строк на момент фикса), но так все три источника
  // одинаково защищены от будущего роста, без исключений на "эта
  // маленькая, ладно так". См. заголовочный комментарий файла.
  const trustedData = await fetchAllRows(async (from, to) => {
    return await supabase
      .from('trusted_expressions_v1')
      .select(`
        id,
        lemma,
        display_form,
        normalized_key,
        pos,
        expression_subtype
      `)
      .not('normalized_key', 'is', null)
      .order('id', { ascending: true })
      .range(from, to);
  });

  for (const row of trustedData) {
    addExpression(row);
  }

  // 2. Linked expressions, plus own Ordbøkene sub-articles awaiting their first card.
  // C-1201-01: recognition must precede card creation; admission still verifies the whole unit.
  // ФИКС (22.08.2026): ГЛАВНОЕ место сегодняшнего бага — было 1743 строки
  // без пагинации, PostgREST обрезал до ~1000. См. заголовочный комментарий
  // файла для полного разбора последствий (осиротевшие expression_id).
  const catalogData = await fetchAllRows(async (from, to) => {
    return await supabase
      .from('expression_catalog')
      .select(`
        id,
        lemma,
        normalized_key,
        lexeme_id,
        expression_subtype,
        verification_status
      `)
      .or('lexeme_id.not.is.null,ordbokene_status.eq.sub_article')
      .order('id', { ascending: true })
      .range(from, to);
  });

  for (const row of catalogData) {
    addExpression({
      id: row.id,
      lemma: row.lemma,
      display_form: row.lemma,
      normalized_key: row.normalized_key || row.lemma,
      pos: 'expression',
      expression_subtype: row.expression_subtype,
    });
  }

  // 3. Legacy expressions from lexemes.
  // This is required to restore v6 behavior:
  // old analyzer used lexemes where pos = expression.
  //
  // ФИКС (22.08.2026): тоже было 1783 строки без пагинации — этот
  // источник и подставлял устаревшие id вместо "дыр" источника 2, когда
  // тот был обрезан. Пагинирован по той же причине.
  const lexemeExpressionData = await fetchAllRows(async (from, to) => {
    return await supabase
      .from('lexemes')
      .select(`
        id,
        lemma,
        display_form,
        pos,
        expression_data (
          expression_subtype
        )
      `)
      .eq('pos', 'expression')
      .order('id', { ascending: true })
      .range(from, to);
  });

  const legacyCatalogIds = new Map(catalogData.map((row: any) => [String(row.lexeme_id), String(row.id)]));
  for (const row of lexemeExpressionData) {
    const catalogId = legacyCatalogIds.get(String(row.id));
    // A legacy lexeme without a catalog row still participates in matching;
    // its lexeme ID remains separate from expression_catalog identity.
    const expressionData = Array.isArray(row.expression_data)
      ? row.expression_data[0]
      : null;

    addExpression({
      id: catalogId ?? String(row.id),
      legacy_lexeme_id: catalogId ? undefined : String(row.id),
      lemma: row.lemma,
      display_form: row.display_form || row.lemma,
      normalized_key: row.lemma,
      pos: 'expression',
      expression_subtype: expressionData?.expression_subtype ?? null,
    });
  }

  // C-1123-31: spellings of entries with alternatives, after every main key (see addExpression)
  for (const [variantKey, item] of pendingVariantKeys) putKey(variantKey, item);
  const variantKeys = pendingVariantKeys.length;

  console.log('[LOAD EXPRESSIONS]', {
    total: dict.size,
    trusted_rows: trustedData.length,
    catalog_rows: catalogData.length,
    legacy_rows: lexemeExpressionData.length,
    variant_keys: variantKeys,
    has_ta_med: dict.has('ta med'),
    has_ta_imot: dict.has('ta imot'),
    has_ta_opp: dict.has('ta opp'),
    has_ta_seg_av: dict.has('ta seg av'),
    has_finne_ut: dict.has('finne ut'),
    has_gå_fra_hverandre: dict.has('gå fra hverandre'),
    sample: [...dict.keys()].slice(0, 30),
  });

  return dict;
}

async function loadVerbMaps(): Promise<VerbMaps> {
  return await loadVerbMapsV2();
}

async function loadVerbMapsV2(): Promise<VerbMaps> {
  const data = await fetchAllRows(async (from, to) => {
    return await supabase
      .from('lexeme_form_display_v2')
      .select('lexeme_id, lemma, form_key, primary_values')
      .eq('dictionary_code', 'bm')
      .eq('pos', 'verb')
      .in('form_key', ['infinitive', 'present', 'past_participle'])
      .order('lexeme_id', { ascending: true })
      .order('display_order', { ascending: true })
      .range(from, to);
  });

  const byLexeme = new Map<string, {
    lemma: string;
    infinitives: string[];
    presents: string[];
    participles: string[];
  }>();

  for (const row of data as any[]) {
    const id = String(row.lexeme_id ?? '');
    if (!id) continue;
    const entry = byLexeme.get(id) ?? {
      lemma: normalize(row.lemma ?? ''),
      infinitives: [],
      presents: [],
      participles: [],
    };
    const values = Array.isArray(row.primary_values)
      ? row.primary_values
        .map((value: unknown) => normalize(String(value)))
        .filter(Boolean)
      : [];
    if (row.form_key === 'infinitive') entry.infinitives.push(...values);
    if (row.form_key === 'present') entry.presents.push(...values);
    if (row.form_key === 'past_participle') entry.participles.push(...values);
    byLexeme.set(id, entry);
  }

  const presensToInfinitiv = new Map<string, string>();
  const perfektumToInfinitiv = new Map<string, string>();
  for (const entry of byLexeme.values()) {
    const infinitiv = entry.infinitives[0] || entry.lemma;
    if (!infinitiv) continue;
    for (const present of entry.presents) {
      presensToInfinitiv.set(present, infinitiv);
    }
    for (const participle of entry.participles) {
      perfektumToInfinitiv.set(participle, infinitiv);
    }
  }

  return { presensToInfinitiv, perfektumToInfinitiv };
}


// ============================================================================
// CONTEXTUAL POS FALLBACKS (v1.4)
//
// PostgreSQL RPC уже получает контекст, но для части омонимов в БД может не
// быть полной form-variant связи. Поэтому перед передачей кандидатов в
// grammar-parser мы:
//   1) нормализуем POS для общеизвестных местоимений, если старая строка
//      lexemes всё ещё имеет pos='unknown';
//   2) при необходимости догружаем альтернативную лексему по lemma+pos:
//        nå  -> adverb
//        sin/sitt/sine -> pronoun, lemma=sin
//
// Это не подменяет RPC и не создаёт искусственные UUID: дополнительный
// кандидат добавляется только если соответствующая реальная лексема уже
// существует в public.lexemes.
// ============================================================================

const KNOWN_PRONOUN_SURFACES = new Set([
  'jeg', 'du', 'han', 'hun', 'hen', 'vi', 'dere', 'de',
  'meg', 'deg', 'ham', 'henne', 'oss', 'dem',
  'den', 'det', 'seg',
]);

const POS_FALLBACK_CACHE = new Map<string, SurfaceResolution | null>();

function normalizeKnownResolutionPos(
  surfaceForm: string,
  resolution: SurfaceResolution,
): SurfaceResolution {
  const surface = normalizeExpression(surfaceForm);

  if (
    KNOWN_PRONOUN_SURFACES.has(surface) &&
    String(resolution.pos ?? '').toLowerCase() === 'unknown'
  ) {
    return {
      ...resolution,
      pos: 'pronoun',
      grammatical_features: {
        ...(resolution.grammatical_features ?? {}),
        pos_override: 'known_pronoun_surface',
      },
      confidence:
        resolution.confidence === 'low' ? 'high' : resolution.confidence,
    };
  }

  return resolution;
}

async function loadLexemeFallbackResolution(
  lemma: string,
  pos: string,
  surfaceForm: string,
  formType: string,
  featureReason: string,
): Promise<SurfaceResolution | null> {
  const cacheKey = `${lemma}::${pos}::${formType}`;

  if (POS_FALLBACK_CACHE.has(cacheKey)) {
    return POS_FALLBACK_CACHE.get(cacheKey) ?? null;
  }

  const { data, error } = await supabase
    .from('lexemes')
    .select('id, lemma, pos')
    .eq('lemma', lemma)
    .eq('pos', pos)
    // D10 15.10.2026: with a second homograph card (bok II) the main card
    // (empty homograph_key) comes first instead of a random one.
    .order('homograph_key', { ascending: true })
    .limit(1)
    .maybeSingle();

  if (error) {
    console.warn('[SURFACE FALLBACK LOOKUP FAILED]', {
      lemma,
      pos,
      surfaceForm,
      error: error.message,
    });
    POS_FALLBACK_CACHE.set(cacheKey, null);
    return null;
  }

  if (!data?.id) {
    POS_FALLBACK_CACHE.set(cacheKey, null);
    return null;
  }

  const resolution: SurfaceResolution = {
    lexeme_id: data.id,
    lemma: data.lemma,
    pos: data.pos,
    form_type: formType,
    grammatical_features: {
      surface: surfaceForm,
      resolver: 'contextual_lexeme_fallback',
      reason: featureReason,
    },
    confidence: 'high',
    source: 'lexemes',
  };

  POS_FALLBACK_CACHE.set(cacheKey, resolution);
  return resolution;
}

function hasResolution(
  resolutions: SurfaceResolution[],
  lemma: string,
  pos: string,
): boolean {
  return resolutions.some(
    (row) =>
      normalizeExpression(row.lemma) === normalizeExpression(lemma) &&
      String(row.pos ?? '').toLowerCase() === pos,
  );
}

// ФИКС (v1.3): resolveSurfaceForm теперь возвращает МАССИВ вариантов, а не
// один. Раньше брался только data[0] — первая строка ответа RPC, даже если
// RPC вернула несколько (что теперь происходит намеренно для слов без
// контекста — см. shared параметр context ниже и комментарий в
// resolve_surface_form SQL). Обратная совместимость: если RPC вернула ровно
// одну строку (как раньше для однозначных слов), массив будет содержать
// один элемент — вызывающий код (grammar-parser.ts) обрабатывает оба
// случая одинаково через цикл.
// D10 (11.10.2026): candidates come from resolve_surface_form_v2, which reads
// the canonical V2 forms (lexeme_form_display_v2) and exact lexemes; the
// legacy resolve_surface_form (emptied legacy form tables) is no longer
// called. The legacy context choice is reproduced in surface-resolver-v2.ts.
// GRAMMAR GRAPH (future): see the header of surface-resolver-v2.ts.
type SurfaceCandidateCache = Map<string, Promise<SurfaceCandidateV2[]>>;

function loadSurfaceCandidatesV2(
  cache: SurfaceCandidateCache,
  surfaceForm: string | null | undefined,
): Promise<SurfaceCandidateV2[]> {
  const key = normalizeSurface(surfaceForm);
  if (!key) return Promise.resolve([]);
  const cached = cache.get(key);
  if (cached) return cached;
  const request = (async () => {
    const { data, error } = await supabase.rpc('resolve_surface_form_v2', {
      p_surface_form: String(surfaceForm),
    });
    if (error) throw error;
    return (Array.isArray(data) ? data : [])
      .filter((row: any) => row?.lexeme_id && row?.lemma) as SurfaceCandidateV2[];
  })();
  cache.set(key, request);
  request.catch(() => cache.delete(key));
  return request;
}

// One cache per request: neighbour lookups reuse the candidates of the
// neighbouring tokens, so a text costs about one RPC per distinct word.
function createSurfaceResolver() {
  const cache: SurfaceCandidateCache = new Map();
  return (surfaceForm: string, context?: SurfaceFormContext) =>
    resolveSurfaceForm(cache, surfaceForm, context);
}

async function resolveSurfaceForm(
  cache: SurfaceCandidateCache,
  surfaceForm: string,
  context?: SurfaceFormContext,
): Promise<SurfaceResolution[]> {
  const resolutionContext: SurfaceFormContext = {
    prevToken: context?.prevToken ?? null,
    nextToken: context?.nextToken ?? null,
    precededByInfinitiveMarker: context?.precededByInfinitiveMarker ?? false,
  };

  const rows = await loadSurfaceCandidatesV2(cache, surfaceForm);

  let neighbours = neighbourPos(null, null);
  if (needsNeighbours(rows, resolutionContext)) {
    const [prevRows, nextRows] = await Promise.all([
      resolutionContext.prevToken
        ? loadSurfaceCandidatesV2(cache, resolutionContext.prevToken)
        : Promise.resolve(null),
      resolutionContext.nextToken
        ? loadSurfaceCandidatesV2(cache, resolutionContext.nextToken)
        : Promise.resolve(null),
    ]);
    neighbours = neighbourPos(prevRows, nextRows);
  }

  const resolutions: SurfaceResolution[] = selectByContext(
    rows,
    resolutionContext,
    neighbours,
  ).map((resolution) => normalizeKnownResolutionPos(surfaceForm, resolution));

  const surface = normalizeExpression(surfaceForm);

  // "nå" может быть глаголом "достигать" и наречием "сейчас".
  // Если RPC вернула только глагол, добавляем существующую adverb-лексему
  // как альтернативу. Окончательный выбор делает grammar-parser по контексту.
  if (surface === 'nå' && !hasResolution(resolutions, 'nå', 'adverb')) {
    const adverbFallback = await loadLexemeFallbackResolution(
      'nå',
      'adverb',
      surfaceForm,
      'base',
      'nå_adverb_candidate',
    );

    if (adverbFallback) {
      resolutions.push(adverbFallback);
    }
  }

  // Притяжательное местоимение sin имеет формы sin/sitt/sine.
  // Если RPC увидела в "sitt" только imperative глагола sitte, догружаем
  // реальную pronoun-лексему sin и передаём оба варианта parser'у.
  if (
    ['sin', 'sitt', 'sine'].includes(surface) &&
    !hasResolution(resolutions, 'sin', 'pronoun')
  ) {
    const pronounFallback = await loadLexemeFallbackResolution(
      'sin',
      'pronoun',
      surfaceForm,
      surface === 'sitt'
        ? 'possessive_neuter'
        : surface === 'sine'
        ? 'possessive_plural'
        : 'possessive_common',
      'possessive_pronoun_candidate',
    );

    if (pronounFallback) {
      resolutions.push(pronounFallback);
    }
  }

  return resolutions;
}

async function loadLexeme360NetworkCandidates(
  rootLemmas: string[],
  existingExpressionIds: Set<string>,
): Promise<Lexeme360CandidateRow[]> {
  if (!rootLemmas.length) return [];

  const { data, error } = await supabase
    .from('expression_catalog')
    .select(`
      id,
      lemma,
      root_lemma,
      lexeme_id,
      expression_subtype,
      verification_status,
      verification
    `)
    .in('root_lemma', rootLemmas)
    .not('lemma', 'is', null)
    .order('root_lemma')
    .order('lemma');

  if (error) throw error;

  const byRootCount = new Map<string, number>();
  const result: Lexeme360CandidateRow[] = [];

  for (const row of data ?? []) {
    const id = String(row.id ?? '');
    const lemma = normalizeExpression(row.lemma ?? '');
    const root = normalizeRootLemma(row.root_lemma ?? '');

    if (!id || !lemma || !root) continue;
    if (existingExpressionIds.has(id)) continue;
    if (lemma.includes('/')) continue;
    if (/[гґ]/i.test(lemma)) continue;

    const count = byRootCount.get(root) ?? 0;
    if (count >= MAX_360_CANDIDATES_PER_ROOT) continue;

    byRootCount.set(root, count + 1);

    result.push({
      ...row,
    } as Lexeme360CandidateRow);
  }

  console.log('[LEXEME360 FAMILY]', {
    roots: rootLemmas,
    found: result.length,
    items: result.map((r) => ({
      lemma: r.lemma,
      root_lemma: r.root_lemma,
      lexeme_id: r.lexeme_id,
      subtype: r.expression_subtype,
      verification_status: r.verification_status,
      card_type: r.lexeme_id ? 'ready' : 'candidate',
    })),
  });

  return result;
}

async function addLexeme360NetworkCandidates(
  items: PlannedItem[],
): Promise<{
  roots: string[];
  added: number;
  candidates: Lexeme360CandidateRow[];
}> {
  const roots = collectRootLemmasFor360(items);

  const existingExpressionIds = new Set(
    items
      .map((item) => item.expression_id)
      .filter((id): id is string => Boolean(id)),
  );

  const candidates = await loadLexeme360NetworkCandidates(
    roots,
    existingExpressionIds,
  );

  if (!candidates.length) {
    return {
      roots,
      added: 0,
      candidates: [],
    };
  }

  const existingNormalizedExpressions = new Set(
    items
      .filter((item) => item.match_type === 'expression')
      .map((item) =>
        normalizeExpression(item.normalized_lemma || item.normalized_input)
      )
      .filter(Boolean),
  );

  let tokenPosition = items.length;
  let added = 0;

  for (const candidate of candidates) {
    const normalizedExpression = normalizeExpression(candidate.lemma);
    const root = normalizeRootLemma(candidate.root_lemma);

    if (!normalizedExpression || existingNormalizedExpressions.has(normalizedExpression)) {
      continue;
    }

    items.push({
      raw_input: candidate.lemma,
      normalized_input: normalizedExpression,
      normalized_lemma: normalizedExpression,
      surface_form: candidate.lemma,
      pos: 'expression',
      match_type: 'expression',
      expression_id: candidate.id,
      token_start: tokenPosition,
      token_end: tokenPosition,
      expression_subtype: candidate.expression_subtype ?? null,
      resolved: candidate.lexeme_id
        ? {
            lexeme_id: candidate.lexeme_id,
            lemma: normalizedExpression,
            pos: 'expression',
            form_type: 'expression',
            grammatical_features: {
              resolver: 'lexeme360_network',
              expression_id: candidate.id,
              root_lemma: root,
              verification_status: candidate.verification_status ?? null,
              verification: candidate.verification ?? null, // ДОБАВЛЕНО
              expression_subtype: candidate.expression_subtype ?? null,
            },
            confidence: 'high',
            source: 'lexeme360_network',
          }
        : null,
      match_strategy: 'lexeme360_network_candidate',
      compound_normalized: null,
      network_root_lemma: root,
    });

    tokenPosition++;
    added++;
    existingNormalizedExpressions.add(normalizedExpression);
  }

  return {
    roots,
    added,
    candidates,
  };
}

// ФИКС: dedupePlannedItems — финальный защитный проход по всему массиву
// plannedItems перед вставкой в БД.
function dedupePlannedItems(items: PlannedItem[]): PlannedItem[] {
  const seen = new Set<string>();
  const result: PlannedItem[] = [];
  let removed = 0;

  for (const item of items) {
    const posKey = item.resolved?.pos ?? item.pos ?? 'unknown';
    const key = item.expression_id
      ? `expr:${item.expression_id}:${item.token_start}:${item.token_end}`
      : `${item.match_type}:${normalizeExpression(item.normalized_lemma || item.normalized_input)}:${item.token_start}:${item.token_end}:${posKey}`;

    if (seen.has(key)) {
      removed++;
      continue;
    }

    seen.add(key);
    result.push(item);
  }

  if (removed > 0) {
    console.log('[DEDUPE PLANNED ITEMS]', {
      before: items.length,
      after: result.length,
      removed,
    });
  }

  return result;
}

async function insertSourceChecksBatch(
  jobId: string,
  rows: Array<{
    itemId: string;
    lexemeId: string | null;
    query: string;
    surfaceForm: string;
    queryType: 'expression' | 'token';
  }>,
) {
  const sourceRows = rows.flatMap((row) =>
    SOURCES.map((source) => ({
      job_id: jobId,
      item_id: row.itemId,
      lexeme_id: row.lexemeId,
      source,
      stage: 'lemma',
      query: row.query,
      surface_form: row.surfaceForm,
      query_type: row.queryType,
      status: 'pending',
      attempt_count: 0,
      max_attempts: 3,
      evidence: {},
      urls: [],
      verification_version: 1,
    }))
  );

  if (!sourceRows.length) return;

  const { error } = await supabase
    .from('lexeme_source_checks')
    .insert(sourceRows);

  if (error) throw error;
}

async function queueSkippedItemsForEnrichment(
  entries: Array<{ kind: 'lexeme' | 'expression'; id: string }>,
) {
  if (!entries.length) return;

  const uniqueLexemeIds = [
    ...new Set(
      entries.filter((e) => e.kind === 'lexeme').map((e) => e.id),
    ),
  ];
  const uniqueExpressionIds = [
    ...new Set(
      entries.filter((e) => e.kind === 'expression').map((e) => e.id),
    ),
  ];

  if (uniqueLexemeIds.length > 0) {
    const { error: lexemeEnrichmentError } = await supabase
      .from('lexeme_semantic_enrichment')
      .upsert(
        uniqueLexemeIds.map((lexeme_id) => ({
          lexeme_id,
          status: 'pending',
          updated_at: new Date().toISOString(),
        })),
        { onConflict: 'lexeme_id' },
      );

    if (lexemeEnrichmentError) {
      console.error(
        '[SKIP-VERIFIED ENRICHMENT QUEUE] lexeme upsert failed:',
        lexemeEnrichmentError,
      );
    }
  }

  if (uniqueExpressionIds.length > 0) {
    const { error: expressionEnrichmentError } = await supabase
      .from('expression_semantic_enrichment')
      .upsert(
        uniqueExpressionIds.map((expression_id) => ({
          expression_id,
          status: 'pending',
          updated_at: new Date().toISOString(),
        })),
        { onConflict: 'expression_id' },
      );

    if (expressionEnrichmentError) {
      console.error(
        '[SKIP-VERIFIED ENRICHMENT QUEUE] expression upsert failed:',
        expressionEnrichmentError,
      );
    }
  }
}

async function insertItems(jobId: string, items: PlannedItem[]) {
  let expressionItems = 0;
  let tokenItems = 0;
  let lexeme360NetworkItems = 0;
  let generatedExpressionCandidates = 0;
  let skippedAlreadyVerified = 0;
  let homonymRechecksForced = 0;
  let surfaceProbeItems = 0;

  const sourceCheckRows: Array<{
    itemId: string;
    lexemeId: string | null;
    query: string;
    surfaceForm: string;
    queryType: 'expression' | 'token';
  }> = [];

  const enrichmentQueue: Array<{ kind: 'lexeme' | 'expression'; id: string }> = [];

  for (const item of items) {
    // D10 27.10.2026 (agreed): a surface probe waits at its own stage without
    // source checks; job-orchestrator asks Ordbøkene once and either splits
    // it into part-of-speech items (normal path) or closes it.
    if (item.match_strategy === SURFACE_PROBE_STRATEGY) {
      const { error: probeError } = await supabase
        .from('lexeme_processing_items')
        .insert({
          job_id: jobId,
          expression_id: null,
          lexeme_id: null,
          raw_input: item.raw_input,
          normalized_input: item.normalized_input,
          normalized_lemma: item.normalized_lemma,
          surface_form: item.surface_form,
          pos: null,
          match_type: 'token',
          status: 'pending',
          current_stage: SURFACE_PROBE_STAGE,
          attempt_count: 0,
          max_attempts: 3,
          result_summary: {
            ingestion_version: INGESTION_VERSION,
            token_start: item.token_start,
            token_end: item.token_end,
            usage_context: (item as any).usage_context ?? null,
            match_strategy: SURFACE_PROBE_STRATEGY,
            probe_version: 'd10_surface_probe_v1',
          },
        });
      if (probeError) throw probeError;
      tokenItems++;
      surfaceProbeItems++;
      continue;
    }

    const skip = Boolean((item as any).skip_source_checks);
    const isExpressionPath = item.match_type === 'expression';

    const { data, error } = await supabase
      .from('lexeme_processing_items')
      .insert({
        job_id: jobId,
        expression_id: item.expression_id,
        lexeme_id:
          skip && !isExpressionPath ? (item.resolved?.lexeme_id ?? null) : null,
        raw_input: item.raw_input,
        normalized_input: item.normalized_input,
        normalized_lemma: item.normalized_lemma,
        surface_form: item.surface_form,
        pos: item.pos,
        match_type: item.match_type,
        status: skip ? 'done' : 'pending',
        current_stage: skip ? 'semantic_audit' : 'source_checks',
        attempt_count: 0,
        max_attempts: 3,
        result_summary: {
          ingestion_version: INGESTION_VERSION,
          token_start: item.token_start,
          token_end: item.token_end,
          usage_context: (item as any).usage_context ?? null,
          expression_subtype: item.expression_subtype ?? null,
          verification_status: (item as any).verification_status ?? null,
          match_strategy: item.match_strategy ?? null,
          compound_normalized: item.compound_normalized ?? null,
          network_root_lemma: item.network_root_lemma ?? null,
          resolved_lexeme_id: item.resolved?.lexeme_id ?? null,
          resolved_lemma: item.resolved?.lemma ?? null,
          resolved_pos: item.resolved?.pos ?? null,
          resolved_form_type: item.resolved?.form_type ?? null,
          resolved_confidence: item.resolved?.confidence ?? null,
          resolved_source: item.resolved?.source ?? null,
          resolved_features:
            item.resolved?.grammatical_features ?? null,
          ...(skip
            ? {
                promotion_status: 'already_verified_skip',
                promotion_version: 'ingestion_skip_already_verified_v1',
              }
            : {}),
          ...((item as any)._homonym_recheck_forced
            ? {
                homonym_recheck_forced: true,
                homonym_recheck_version: 'homonym_recheck_v1',
              }
            : {}),
        },
      })
      .select('id')
      .single();

    if (error) throw error;

    if (item.match_type === 'expression') {
      expressionItems++;
    } else {
      tokenItems++;
    }

    if (item.match_strategy === 'lexeme360_network_candidate') {
      lexeme360NetworkItems++;
    }

    if (item.match_strategy === 'candidate_generator') {
      generatedExpressionCandidates++;
    }

    if ((item as any)._homonym_recheck_forced) {
      homonymRechecksForced++;
    }

    if (skip) {
      skippedAlreadyVerified++;

      if (isExpressionPath && item.expression_id) {
        enrichmentQueue.push({ kind: 'expression', id: item.expression_id });
      } else if (!isExpressionPath && item.resolved?.lexeme_id) {
        enrichmentQueue.push({ kind: 'lexeme', id: item.resolved.lexeme_id });
      }

      continue;
    }

    const verificationQuery =
      item.match_type === 'expression'
        ? item.normalized_lemma
        : (item.normalized_lemma || item.normalized_input);

    sourceCheckRows.push({
      itemId: data.id,
      lexemeId: item.resolved?.lexeme_id ?? null,
      query: verificationQuery,
      surfaceForm: item.surface_form,
      queryType: item.match_type,
    });
  }

  await insertSourceChecksBatch(jobId, sourceCheckRows);
  await queueSkippedItemsForEnrichment(enrichmentQueue);

  return {
    expressionItems,
    tokenItems,
    lexeme360NetworkItems,
    generatedExpressionCandidates,
    skippedAlreadyVerified,
    homonymRechecksForced,
    surfaceProbeItems,
  };
}

async function triggerOrchestrator(jobId: string) {
  const response = await fetch(
    `${SUPABASE_URL}/functions/v1/job-orchestrator`,
    {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        job_id: jobId,
      }),
    },
  );

  let payload: unknown = null;

  try {
    payload = await response.json();
  } catch {
    payload = null;
  }

  if (!response.ok) {
    throw new Error(
      `job-orchestrator failed for job ${jobId}: ${response.status} ${response.statusText} ${JSON.stringify(payload)}`,
    );
  }

  return payload;
}

serve(withSupabase({ auth: 'user' }, async (req, context) => {
  try {
    const authenticatedUserId = context.userClaims?.id?.trim() ?? '';

    if (!authenticatedUserId) {
      return Response.json(
        { ok: false, error: 'Unauthorized' },
        { status: 401, headers: corsHeaders },
      );
    }

    const body = await req.json().catch(() => ({}));
    const text = String(body.text || '').trim();

    // analysis_mode is separate from the parser's existing mode=word_list.
    // audit: every submitted occurrence is written as a job (source checks,
    //        promotion, enrichment, admission) — automatic database write.
    // read:  the same analysis is returned as a preview; nothing is written.
    //        The app saves only the words the user selects, by calling
    //        analysis_mode=audit + mode=word_list with those words.
    const analysisMode = body.analysis_mode ?? 'audit';
    if (analysisMode !== 'audit' && analysisMode !== 'read') {
      return Response.json({ ok: false, error: 'INVALID_ANALYSIS_MODE' },
        { status: 400, headers: corsHeaders });
    }
    const readOnly = analysisMode === 'read';

    const isolatedMode = body.mode === 'word_list';

    console.log('[ENCODING DEBUG] raw text:', text);
    console.log(
      '[ENCODING DEBUG] char codes:',
      Array.from(text.slice(0, 20)).map((c) => c.charCodeAt(0)),
    );

    if (!text) {
      return Response.json(
        {
          ok: false,
          error: 'Text is required',
        },
        {
          status: 400,
          headers: corsHeaders,
        },
      );
    }

    const expressionDict = await loadExpressions();

    console.log('[PARSER DICT]', {
      size: expressionDict.size,
      has_ta_med: expressionDict.has('ta med'),
      has_ta_imot: expressionDict.has('ta imot'),
      has_ta_opp: expressionDict.has('ta opp'),
      has_ta_seg_av: expressionDict.has('ta seg av'),
      has_finne_ut: expressionDict.has('finne ut'),
      has_gå_fra_hverandre: expressionDict.has('gå fra hverandre'),
      sample: [...expressionDict.keys()].slice(0, 30),
    });

    const verbMaps = await loadVerbMaps();

    const surfaceResolver = createSurfaceResolver();
    const plannedItems: PlannedItem[] = [];

    if (isolatedMode) {
      // Word list with one entry per line (the app's "save selected" sends
      // this): every line is planned on its own, so neighbouring entries can
      // never be joined into an expression or a generated candidate. Token
      // positions stay unique across lines.
      // C-1201-10: entries are also separated by commas and semicolons (a list typed in Check: "frisk, ta det med
      // ro, holde seg inne" was planned as one text - the parser drops commas); one entry alone is planned the same way.
      let tokenOffset = 0;
      for (const line of text.split(/\r?\n|[,;]/)) {
        if (!line.trim()) continue;
        const lineItems = await planItems(
          line,
          expressionDict,
          verbMaps,
          surfaceResolver,
          { isolatedMode },
        );
        // C-1123-49: no candidate across a sentence end
        lineItems.push(...generateExpressionCandidates(lineItems, sentenceEndTokens(line)));
        // C-1201-10: the whole entry as one candidate when no found expression covers it
        // C-1201-14: and then only the entry - its parts are not planned beside it
        const entryItems = wordListEntryItems(line, lineItems);
        for (const item of entryItems) {
          item.token_start += tokenOffset;
          item.token_end += tokenOffset;
          plannedItems.push(item);
        }
        tokenOffset += tokenize(line).length + 1;
      }
    } else {
      plannedItems.push(...await planItems(
        text,
        expressionDict,
        verbMaps,
        surfaceResolver,
        { isolatedMode },
      ));

      const generatedCandidates = generateExpressionCandidates(plannedItems, sentenceEndTokens(text));
      plannedItems.push(...generatedCandidates);
    }

    // C-1117-04: where each word stood in the text (sentence + position), for the AI's choice of sense
    for (const item of plannedItems as any[]) {
      if (item.usage_context === undefined) {
        item.usage_context = usageContextOf(text, Number(item.token_start), Number(item.token_end), isolatedMode);
      }
    }

    const candidateBridgeResult = await resolveCandidatesAgainstCatalog(
      supabase,
      plannedItems,
    );

    const expressionResolution = await resolveExpressions(
      supabase,
      plannedItems,
    );

    // D10 14.11.2026 (C-1114-01, decided 13.11 / 14.11): the 360 network at intake is OFF — the verified family
    // comes in stage 2 of the job (Ordbøkene + NAOB, by article, per homonym card). Code kept; switch back here.
    const lexeme360Network = LEXEME360_NETWORK_AT_INTAKE
      ? await addLexeme360NetworkCandidates(plannedItems)
      : { roots: [] as string[], added: 0, candidates: [] as Lexeme360CandidateRow[] };

    const dedupedPlannedItems = dedupePlannedItems(plannedItems);
    plannedItems.length = 0;
    plannedItems.push(...dedupedPlannedItems);

    const resolvedLexemeIds = plannedItems
      .map((i) => i.resolved?.lexeme_id)
      .filter((id): id is string => Boolean(id));

    if (resolvedLexemeIds.length > 0) {
      const { data: lexemeData } = await supabase
        .from('lexemes')
        .select('id, cefr_level, frequency_rank, frequency_ipm')
        .in('id', resolvedLexemeIds);

      if (lexemeData?.length) {
        const lexemeMap = new Map(
          lexemeData.map((l) => [
            l.id,
            {
              cefr_level: l.cefr_level ?? null,
              frequency_rank: l.frequency_rank ?? null,
              frequency_ipm: l.frequency_ipm ?? null,
            },
          ])
        );

        for (const item of plannedItems) {
          const lid = item.resolved?.lexeme_id;

          if (lid && lexemeMap.has(lid)) {
            const meta = lexemeMap.get(lid)!;
            (item as any).cefr_level = meta.cefr_level;
            (item as any).frequency_rank = meta.frequency_rank;
            (item as any).frequency_ipm = meta.frequency_ipm;

          }
        }
      }
    }

    // Read mode: planning above only reads the database. Return the preview
    // before any job, item or source check is created.
    if (readOnly) {
      return Response.json(
        {
          ok: true,
          analysis_mode: 'read',
          job: null,
          ingestion: {
            planned_items: plannedItems,
            candidate_catalog_bridge_matched: candidateBridgeResult.matched,
            candidate_catalog_bridge_unmatched: candidateBridgeResult.unmatched,
            resolved_expressions: expressionResolution.resolved,
            unresolved_expressions: expressionResolution.unresolved,
            lexeme360_roots: lexeme360Network.roots,
            lexeme360_candidates_found: lexeme360Network.candidates.length,
          },
          orchestrator: null,
        },
        {
          headers: {
            ...corsHeaders,
            'Content-Type': 'application/json',
          },
        },
      );
    }

    // D10 27.10.2026 (agreed): a single word / selected words (word_list,
    // audit only) that the database knows only as a form of other lemmas is
    // also asked as a headword of its own (bar -> bar noun / adjective).
    // Whole-text analysis is not affected.
    if (isolatedMode) {
      const probes = planSurfaceLemmaProbes(plannedItems, normalizeExpression);
      for (const probe of probes) {
        plannedItems.push({
          ...probe,
          pos: null,
          match_type: 'token',
          expression_id: null,
          resolved: null,
          match_strategy: SURFACE_PROBE_STRATEGY,
          compound_normalized: null,
          network_root_lemma: null,
        });
      }
    }

    // D10 07.11.2026 (agreed, D10_analysis_skip_since_v1): whole-text
    // analysis only. Cards fully processed by a text analysis on or after
    // analysis_skip_config_v1.skip_since are not written again (no source
    // checks, no enrichment, no semantic-audit queue). The SQL function
    // decides; when it fails or the setting is empty nothing is skipped.
    // Word lists (Check, saving selected words) always run in full.
    const allPlannedItems: PlannedItem[] = [...plannedItems];
    let skippedSince: PlannedItem[] = [];
    let skipSince: string | null = null;
    let skipError: string | null = null;
    if (!isolatedMode) {
      const ids = collectSkipIds(plannedItems as any[], SURFACE_PROBE_STRATEGY);
      if (ids.lexemeIds.length || ids.expressionIds.length) {
        const { data: skipRows, error: skipRpcError } = await supabase.rpc('d10_analysis_skip_cards_v1', {
          p_lexeme_ids: ids.lexemeIds,
          p_expression_ids: ids.expressionIds,
        });
        if (skipRpcError) {
          skipError = skipRpcError.message ?? String(skipRpcError);
          console.warn('[analysis-skip-since] check failed, nothing skipped:', skipError);
        } else {
          const skipLexemes = new Set<string>();
          const skipExpressions = new Set<string>();
          for (const row of (skipRows ?? []) as any[]) {
            if (row?.skip_since && !skipSince) skipSince = String(row.skip_since);
            if (row?.kind === 'lexeme' && row?.id) skipLexemes.add(String(row.id));
            if (row?.kind === 'expression' && row?.id) skipExpressions.add(String(row.id));
          }
          const split = splitSkipped(plannedItems, skipLexemes, skipExpressions, SURFACE_PROBE_STRATEGY);
          skippedSince = split.skipped;
          plannedItems.splice(0, plannedItems.length, ...split.keep);
        }
      }
    }
    const skipSummary = {
      skipped_processed_since: skippedSince.length,
      skipped_processed_since_date: skipSince,
      skipped_processed_since_words: skippedWords(skippedSince as any[]),
      ...(skipError ? { skipped_processed_since_error: skipError } : {}),
    };

    // Every word of the text was already processed since the date: no job.
    if (!plannedItems.length && skippedSince.length) {
      return Response.json(
        {
          ok: true,
          analysis_mode: 'audit',
          job: null,
          all_skipped_processed_since: true,
          message: `All ${skippedSince.length} items were already processed since ${skipSince ?? 'the configured date'}`,
          ingestion: {
            planned_items: allPlannedItems,
            ...skipSummary,
          },
        },
        { headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      );
    }

    // Audit mode: the job is created only after planning succeeded, so a
    // planning error no longer leaves an empty job behind.
    const { data: jobId, error: jobError } = await supabase.rpc(
      'create_empty_text_analysis_job',
      {
        p_text: text,
        // Ownership is derived only from the verified session JWT.
        // A caller-supplied user_id must never be trusted.
        p_user_id: authenticatedUserId,
        p_ingestion_version: INGESTION_VERSION,
      },
    );

    if (jobError) throw jobError;

    // Every expression also receives fresh job-scoped source checks.

    const {
      expressionItems,
      tokenItems,
      lexeme360NetworkItems,
      generatedExpressionCandidates,
      skippedAlreadyVerified,
      homonymRechecksForced,
      surfaceProbeItems,
    } = await insertItems(jobId, plannedItems);

    const { error: jobUpdateError } = await supabase
      .from('lexeme_processing_jobs')
      .update({
        total_items: plannedItems.length,
        summary: {
          ingestion_version: INGESTION_VERSION,
          total_items: plannedItems.length,
          expression_items: expressionItems,
          parser_expression_items: expressionItems,
          token_items: tokenItems,
          generated_expression_candidates: generatedExpressionCandidates,
          candidate_catalog_bridge_matched: candidateBridgeResult.matched,
          candidate_catalog_bridge_unmatched: candidateBridgeResult.unmatched,
          lexeme360_network_items: lexeme360NetworkItems,
          lexeme360_roots: lexeme360Network.roots,
          lexeme360_candidates_found: lexeme360Network.candidates.length,
          lexeme360_candidates_added: lexeme360Network.added,
          source_checks_per_item: SOURCES.length,
          skipped_already_verified: skippedAlreadyVerified,
          homonym_rechecks_forced: homonymRechecksForced,
          surface_probe_items: surfaceProbeItems,
          ...skipSummary,
          homonym_recheck_probability: 1,
          isolated_mode: isolatedMode,
          surface_resolver: true,
          compound_normalization: true,
          legacy_aligned_expression_parser: true,
          legacy_expression_lexemes: true,
          candidate_generator: true,
          candidate_catalog_bridge: true,
          expression_resolver: true,
          resolved_expressions: expressionResolution.resolved,
          unresolved_expressions: expressionResolution.unresolved,
          strict_verified_expression_catalog: true,
          lexeme360_network_enrichment: true,
          lexeme360_root_fix: true,
          raw_token_preservation: true,
          batched_source_checks: true,
          skip_already_verified_fix: true,
          word_list_pos_dedup_fix: true,
          homonym_recheck_fix: true,
          paginated_loads_fix: true,
        },
        updated_at: new Date().toISOString(),
      })
      .eq('id', jobId);

    if (jobUpdateError) throw jobUpdateError;

    EdgeRuntime.waitUntil(
      triggerOrchestrator(jobId).catch((error) => {
        console.error(
          'Background job-orchestrator failed:',
          error instanceof Error ? error.message : String(error),
        );
        console.error(
          'Background job-orchestrator stack:',
          error instanceof Error ? error.stack : null,
        );
      }),
    );

    const orchestratorResult = {
      queued: true,
      mode: 'background',
      job_id: jobId,
    };

    const {
      data: job,
      error: jobReadError,
    } = await supabase
      .from('lexeme_processing_jobs')
      .select(`
        id,
        status,
        total_items,
        done_items,
        partial_items,
        failed_items,
        skipped_items,
        summary,
        created_at
      `)
      .eq('id', jobId)
      .single();

    if (jobReadError) throw jobReadError;

    return Response.json(
      {
        ok: true,
        analysis_mode: 'audit',
        job,
        ingestion: {
          planned_items: allPlannedItems,
          ...skipSummary,
          expression_items: expressionItems,
          parser_expression_items: expressionItems,
          token_items: tokenItems,
          generated_expression_candidates: generatedExpressionCandidates,
          candidate_catalog_bridge_matched: candidateBridgeResult.matched,
          candidate_catalog_bridge_unmatched: candidateBridgeResult.unmatched,
          resolved_expressions: expressionResolution.resolved,
          unresolved_expressions: expressionResolution.unresolved,
          lexeme360_network_items: lexeme360NetworkItems,
          lexeme360_roots: lexeme360Network.roots,
          lexeme360_candidates_found: lexeme360Network.candidates.length,
          lexeme360_candidates_added: lexeme360Network.added,
          skipped_already_verified: skippedAlreadyVerified,
          homonym_rechecks_forced: homonymRechecksForced,
          surface_probe_items: surfaceProbeItems,
        },
        orchestrator: orchestratorResult,
      },
      {
        headers: {
          ...corsHeaders,
          'Content-Type': 'application/json',
        },
      },
    );
  } catch (error) {
    console.error('ANALYZE-TEXT ERROR:', error);
    console.error(
      'ANALYZE-TEXT STACK:',
      error instanceof Error ? error.stack : null,
    );

    return Response.json(
      {
        ok: false,
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : null,
      },
      {
        status: 500,
        headers: {
          ...corsHeaders,
          'Content-Type': 'application/json',
        },
      },
    );
  }
}));
