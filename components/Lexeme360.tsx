import { normalizeTier, TIER_COLORS, TIER_RANK } from '../services/verification';
import { formatVariantLemma } from '../supabase/functions/_shared/expression-variants';
import { variantTitleNodes } from './VariantLemmaText';
import { HighlightedExample } from './HighlightedExample';
import { linguisticText } from '../supabase/functions/_shared/example-evidence';
// components/Lexeme360.tsx
// Norsk Trainer App — Lexeme 360° v2
//
// Purpose:
//   Lexeme360 is NOT a generic related-words view.
//   It shows meaning extensions: stable expressions/constructions where
//   the base lemma changes or extends its meaning.
//
// Data model:
//   - lexemes: core lemma, POS, CEFR, frequency, morphology joins
//   - entity_translations: Lexin/Wiktionary translations and definitions
//   - entity_examples: examples
//   - expression_catalog: primary source for meaning extensions
//   - authoritative_semantic_relations: secondary source ONLY for allowed
//     meaning-extension relation types
//
// Excluded from 360 core:
//   - plain collocation
//   - synonym
//   - related/topic/semantic_related
//
// Those may become separate UI blocks later, but they are not meaning change.

import React, { useEffect, useMemo, useState } from 'react';
import {
  ActivityIndicator,
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TouchableOpacity,
  View,
} from 'react-native';

import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { supabase } from '@/services/supabase';
import { t, AppLanguage } from '@/services/i18n';
import { useSettingsStore } from '@/store/settingsStore';
import { addLexemeToLearningFromSupabase } from '@/services/api';
import { fetchFormsMap } from '@/services/formReadModel';
import { cardPos } from '@/services/partOfSpeech';
import { GlassOverlay } from '@/components/ui/glass/GlassOverlay';
import { LevelBadge } from '@/components/LevelBadge';
import {
  Lexeme360Carousel,
  type Lexeme360CarouselItem,
} from '@/components/Lexeme360Carousel';

// ── Constants ────────────────────────────────────────────────────────────────

const LEXEME360_ALLOWED_TYPES = [
  // legacy / internal semantic types
  'particle_variant',
  'expression_family',
  'idiom_extension',
  'grammar_pattern',
  'prepositional_verb',
  'reflexive_expression',
  'collocation_with_shift',

  // expression_catalog subtypes used by the current enrichment pipeline
  'particle_verb',
  'reflexive_particle_verb',
  'reflexive_construction',
  'verb_expression',
  'idiom',

  // C-1117-13 (17.11.2026, update of the notes below): noun roots have a 360 family too now. The server adds a noun's
  // expression in stage 2 only with an own explanation, when the expression classifier says the noun is its semantic
  // core and the expression is not a proverb (C-1117-11). The analyze-text root list below no longer decides that.
  // Most verb-particle/prepositional/reflexive expressions sourced from
  // Ordbokene sub-articles carry this subtype (e.g. "ta opp", "ta imot",
  // "ta seg av"). NOTE: this subtype alone does NOT distinguish verb-based
  // meaning-shift expressions from noun-rooted proverbs/fixed phrases
  // ("barn av sin tid", "brent barn skyr ilden") — both used the same
  // subtype historically.
  //
  // Primary filtering happens during analyze-text root collection
  // (isLexicalRootCandidate / LEXEME360_ROOT_ALLOWED_POS restricts which
  // words are even eligible to become a Lexeme360 root — verb/expression
  // only, no noun). This allowlist here is the second line of defense,
  // against a DIFFERENT category of noise (plain collocations, synonyms,
  // topic-relations — see LEXEME360_EXCLUDED_TYPES below), not against
  // noun-rooted proverbs — that problem is already solved upstream.
  'ordbokene_sub_article',
  'naob_expression',

  // authoritative_semantic_relations relation type
  'has_expression',

  // FUTURE — nouns: we're not currently aware of a verified case where the
  // same NOUN's meaning genuinely SHIFTS the way "ta" + particle does
  // (ta → ta opp, ta seg av, ...). What we've seen under noun roots so far
  // (e.g. "barn") has been proverbs/fixed sayings with a stable meaning,
  // not a shifting one — a different category, intentionally out of scope.
  // If a genuine noun-based meaning-extension family is identified later,
  // add its specific expression_subtype here explicitly, rather than
  // reopening root collection to all nouns.
] as const;

const LEXEME360_ALLOWED_TYPE_SET = new Set<string>(LEXEME360_ALLOWED_TYPES);

const LEXEME360_EXCLUDED_TYPES = new Set<string>([
  'collocation',
  'synonym',
  'antonym',
  'related',
  'related_candidate',
  'semantic_related',
  'topic',
  'usage_context',
]);

const CEFR_COLORS: Record<string, string> = {
  A1: '#16A34A',
  A2: '#22C55E',
  B1: '#2563EB',
  B2: '#3B82F6',
  C1: '#9333EA',
  C2: '#A855F7',
};

// ── Types ────────────────────────────────────────────────────────────────────

type RelatedItem = Lexeme360CarouselItem & {
  expression_subtype?: string;
  // C-1117-12: the checked category of the expression (expression_catalog.category)
  expression_category?: string;
  source_system?: 'expression_catalog' | 'authoritative_semantic_relations';
};

type GrammarForms = {
  infinitiv?: string;
  presens?: string;
  preteritum?: string;
  perfektum?: string;
  gruppe?: string;

  ubest_entall?: string;
  best_entall?: string;
  ubest_flertall?: string;
  best_flertall?: string;
  official_gender?: string;

  positiv?: string;
  intetkjonn?: string;
  flertall?: string;
  komparativ?: string;
  superlativ?: string;
};

type SenseRow = {
  sense_rank: number;
  uk: string;
  en: string;
};

type DefinitionRow = {
  text: string;
  source: string;
};

type ExampleRow = {
  enrichment_evidence?: unknown;
  text: string;
  translation_uk?: string | null;
  cefr_level?: string | null;
  source?: string | null;
};

type Lexeme360Data = {
  id: string;
  lemma: string;
  pos: string;
  translation_ua?: string;
  translation_en?: string;
  // C-1117-06: a second AI translation (another sense of the same basis), shown after the first
  translation_ua_2?: string;
  translation_en_2?: string;
  translation_no?: string;
  cefr_level?: string | null;
  frequency_rank?: number | null;
  frequency_ipm?: number | null;
  all_senses?: SenseRow[];
  definitions: DefinitionRow[];
  examples: ExampleRow[];
  grammar: GrammarForms;
  formAlternatives?: Record<string, string[]>;
  hasFormAlternatives?: boolean;
  regularityMarker?: 'regular' | 'irregular' | 'suppletive' | 'unknown';
  relations: RelatedItem[];
  // ФИКС: исходный lexemeId, с которым открыли Lexeme360 — может
  // отличаться от `id`, если открытая лексема сама оказалась выражением
  // и данные шапки были подгружены для её корня. Используется только для
  // подсветки нужной карточки в карусели, на отображение шапки не влияет.
  requestedId?: string;
};

type TargetMeta = {
  id: string;
  relation_type: string;
  source_system: 'expression_catalog' | 'authoritative_semantic_relations';
  confidence: number;
  expression_subtype?: string;
  sort_score: number;
};

// ── Small helpers ────────────────────────────────────────────────────────────

function normalizeText(value: unknown): string {
  return String(value ?? '').trim();
}

// C-1117-06: "first; second" when a second translation of another sense exists
function withSecondTranslation(first?: string, second?: string) {
  const a = normalizeText(first);
  const b = normalizeText(second);
  return a && b && a.toLocaleLowerCase() !== b.toLocaleLowerCase() ? `${a}; ${b}` : a;
}

// C-1117-06: the rank-2 AI translation, only when the shown translation IS the rank-1 AI translation of these rows
function secondAiTranslation(rows: any[], lang: string, shown: string): string {
  const ai = rows.filter((row: any) => row.language_code === lang && row.source === 'ai_fallback');
  const first = ai.find((row: any) => row.translation_rank === 1);
  const second = ai.find((row: any) => row.translation_rank === 2);
  if (!first || !second || !shown) return '';
  return normalizeText(first.translation).toLocaleLowerCase() === shown.toLocaleLowerCase() ? normalizeText(second.translation) : '';
}

function resolveLang(
  lang?: AppLanguage | string | null,
  isUaLegacy?: boolean,
): AppLanguage {
  if (lang === 'ua' || lang === 'en' || lang === 'no') return lang;
  return isUaLegacy ? 'ua' : 'en';
}

function safeT(key: string, lang: AppLanguage, fallback: string) {
  try {
    const value = t(key as any, lang as any);
    if (value && value !== key) return value;
  } catch {
    // keep fallback
  }

  return fallback;
}

function pickLexemeTranslation(
  item: {
    translation_ua?: string;
    translation_en?: string;
    translation_no?: string;
  },
  lang: AppLanguage,
) {
  const ua = item.translation_ua || '';
  const en = item.translation_en || '';
  const no = item.translation_no || '';

  if (lang === 'ua') return ua || en || no;
  if (lang === 'no') return no || en || ua;
  return en || ua || no;
}

function displayLemmaWithInfinitiveMarker(lemma: string, pos?: string) {
  const value = normalizeText(lemma);
  // D10 16.11.2026 (C-1116-10): exact part of speech ('adverb' is not a verb)
  const safePos = cardPos({ pos });

  if (!value) return value;
  // C-1123-31: the notation decides (a family member may come without its part of speech)
  if (/\[[^\[\]]*\|[^\[\]]*\]/.test(value)) return formatVariantLemma(value.replace(/^å\s+/i, ''));
  if (value.toLowerCase().startsWith('å ')) return safePos === 'expression' ? formatVariantLemma(value) : value;

  if (safePos === 'verb' || safePos === 'expression') {
    // C-1123-31: "[være|bli] skilt" -> "være / bli skilt" (one entry, several spellings)
    return `å ${safePos === 'expression' ? formatVariantLemma(value) : value}`;
  }

  return value;
}

function relationConfidenceToNumber(value: unknown): number {
  if (typeof value === 'number') return value;

  const normalized = normalizeText(value).toLowerCase();
  if (normalized === 'high') return 1;
  if (normalized === 'medium') return 0.7;
  if (normalized === 'low') return 0.45;

  return 0.5;
}

function isAllowedMeaningExtensionType(value: unknown): boolean {
  const type = normalizeText(value);
  return Boolean(type) && LEXEME360_ALLOWED_TYPE_SET.has(type);
}

function isExplicitlyExcludedType(value: unknown): boolean {
  const type = normalizeText(value);
  return Boolean(type) && LEXEME360_EXCLUDED_TYPES.has(type);
}

// ФИКС: subtype-фильтр реально подключён (раньше isAllowedMeaningExtensionType
// и isExplicitlyExcludedType были объявлены, но никогда не вызывались — карусель
// показывала relations без какой-либо фильтрации по expression_subtype).
//
// Правило:
//   - subtype отсутствует (null/'') → пропускаем. Это legacy/network-resolved
//     записи без явной классификации (например старые "ta imot" с
//     expression_subtype: null) — не наказываем за отсутствие метаданных,
//     раз они уже прошли verification_status gate на уровне RPC.
//   - subtype явно в LEXEME360_EXCLUDED_TYPES → блокируем всегда, без лога
//     (это известная, осознанно исключённая категория — не новость).
//   - subtype не пустой, не excluded, но и не в allowlist → блокируем
//     И логируем предупреждение. Это единственный случай, где нужен лог:
//     кто-то новый субтайп начал приходить из воркеров обогащения, а
//     allowlist о нём не знает. Без такого лога это тихо исчезнет из UI,
//     и через несколько месяцев никто не вспомнит, что стоило бы туда
//     заглянуть и решить — расширять allowlist или явно исключить.
function shouldIncludeInLexeme360(subtype: unknown): boolean {
  const type = normalizeText(subtype);
  if (!type) return true;
  if (isExplicitlyExcludedType(type)) return false;

  if (!isAllowedMeaningExtensionType(type)) {
    console.warn(
      '[Lexeme360] Unknown expression_subtype (blocked, not in allowlist):',
      type,
    );
    return false;
  }

  return true;
}

// ФИКС: защита по row.status, дополнительно к subtype. Subtype говорит
// "какая это категория выражения", но не говорит "актуальна ли запись
// прямо сейчас" — если expression_catalog/RPC когда-нибудь получит
// статус вроде 'deleted'/'obsolete' (например, запись помечена устаревшей
// после ручной модерации), это должно блокировать показ независимо от
// того, насколько subtype выглядит легитимным. Сейчас текущие RPC
// (get_lexeme360_ready_expressions_v2 /
// get_lexeme360_candidate_expressions_v2)
// такого поля не возвращают — проверка сейчас no-op, но готова к моменту,
// когда поле появится, без необходимости искать этот код заново.
function isDeletedOrObsoleteStatus(status: unknown): boolean {
  const value = normalizeText(status).toLowerCase();
  return value === 'deleted' || value === 'obsolete';
}

// ФИКС: дедуп при слиянии ready + candidate веток. Их id живут в разных
// пространствах (ready.id = реальный lexeme_id; candidate.id = `candidate-${expression_catalog.id}`),
// поэтому дедуп по id их не поймает — если один и тот же lemma text
// когда-нибудь попадёт в оба RPC одновременно (например, "ta opp" уже
// готово, но по какой-то причине ещё раз всплыло как candidate), в UI
// показались бы два одинаковых элемента карусели. Дешёвая защита: дедуп
// по нормализованной лемме, первое вхождение побеждает — а поскольку
// relations (ready) всегда идут в массиве раньше candidateRelations,
// ready естественным образом получает приоритет над candidate.
function dedupeRelationsByIdentity(items: RelatedItem[]): RelatedItem[] {
  const seen = new Set<string>();
  const result: RelatedItem[] = [];

  for (const item of items) {
    const key = normalizeText((item as RelatedItem & { expressionId?: string }).expressionId || item.id);
    if (!key || seen.has(key)) continue;
    seen.add(key);
    result.push(item);
  }

  return result;
}

function getMeaningExtensionTitle(lang: AppLanguage) {
  if (lang === 'ua') return 'Зміна значення';
  if (lang === 'no') return 'Betydningsendringer';
  return 'Meaning extensions';
}

function getMeaningExtensionSubtitle(lang: AppLanguage) {
  if (lang === 'ua') {
    return 'Стійкі вирази, де базове слово набуває нового значення';
  }

  if (lang === 'no') {
    return 'Faste uttrykk der grunnordet får en ny betydning';
  }

  return 'Fixed expressions where the base word gets a new meaning';
}

// ── Data fetch ───────────────────────────────────────────────────────────────

async function fetchLexeme360(effectiveId: string, requestedId: string): Promise<Lexeme360Data | null> {
  // Family resolution is UUID-based. The database resolves either an exact
  // root lexeme or every root bound to an expression lexeme. No text lookup,
  // client polling or homonym guessing occurs here.

  // 1. Core lexeme. Morphology is loaded through the single configured
  // read model below; nested legacy tables are intentionally not embedded.
  const { data, error } = await supabase
    .from('lexemes')
    .select(`
      id,
      lemma,
      pos,
      cefr_level,
      frequency_rank,
      frequency_ipm
    `)
    .eq('id', effectiveId)
    .single();

  if (error || !data) return null;

  // ФИКС: раньше 5 запросов ниже (formsMap, entity_translations,
  // entity_examples, RPC ready-выражений, RPC кандидатов) шли строго
  // последовательно — await один за другим. Ни один из них не зависит от
  // результата другого (все читают только по effectiveId/lexemeId), но
  // из-за последовательности на мобильной сети открытие карточки занимало
  // 5-10 секунд (5 round-trip'ов подряд вместо одного параллельного
  // "залпа"). Запускаем их через Promise.all.
  const [
    formsMap,
    { data: allTranslations },
    { data: examplesData, error: examplesError },
    { data: canonicalRootTranslations, error: canonicalRootTranslationsError },
    { data: readyExpressions, error: readyExpressionsError },
    { data: candidateExpressions, error: candidateExpressionsError },
  ] = await Promise.all([
    fetchFormsMap([effectiveId]).catch((error) => {
      console.error('Lexeme360 forms load failed:', error);
      return new Map();
    }),
    supabase
      .from('entity_translations')
      .select(
        'language_code, translation, sense_rank, translation_rank, source, translation_type',
      )
      .eq('lexeme_id', effectiveId)
      .in('translation_type', ['primary', 'expression_primary', 'definition'])
      .order('source')
      .order('sense_rank', { ascending: true, nullsFirst: false })
      .order('translation_rank', { ascending: true }),
    supabase.rpc('get_lexeme360_examples_v1', {p_lexeme_ids:[effectiveId],p_expression_ids:[]}),
    supabase.rpc('get_canonical_lexeme_translations_v1', {p_lexeme_ids:[effectiveId]}),
    supabase.rpc('get_lexeme360_ready_expressions_v2', {
      p_lexeme_id: effectiveId,
    }),
    supabase.rpc('get_lexeme360_candidate_display_v1', {
      p_lexeme_id: effectiveId,
    }),
  ]);

  if (canonicalRootTranslationsError) console.error('Lexeme360 translations load failed:', canonicalRootTranslationsError);
  if (examplesError) console.error('Lexeme360 examples load failed:', examplesError);
  const forms = formsMap.get(effectiveId);

  if (readyExpressionsError) {
    console.log('Lexeme360 ready expressions RPC error:', readyExpressionsError);
  }
  if (candidateExpressionsError) {
    console.log('Lexeme360 candidate expressions error:', candidateExpressionsError);
  }

  const lemma = normalizeText((data as any).lemma);

  // 2. Translations + definitions from the new enrichment layer.
  const translations = allTranslations ?? [];

  const pickBest = (lang: string, type: 'primary' | 'expression_primary') => {
    const preferred = translations.filter(
      (row: any) =>
        row.language_code === lang &&
        row.translation_type === type &&
        row.source === 'lexin',
    );

    return (
      preferred.find(
        (row: any) => row.sense_rank === 1 && row.translation_rank === 1,
      )?.translation ??
      preferred.find((row: any) => row.translation_rank === 1)?.translation ??
      preferred[0]?.translation ??
      translations.find(
        (row: any) =>
          row.language_code === lang && row.translation_type === type,
      )?.translation ??
      ''
    );
  };

  const ukTranslation = normalizeText((canonicalRootTranslations ?? []).find((row:any)=>row.language_code==='uk')?.translation);
  const enTranslation = normalizeText((canonicalRootTranslations ?? []).find((row:any)=>row.language_code==='en')?.translation);

  const senseMap = new Map<number, { uk: string; en: string }>();

  for (const row of translations.filter(
    (tr: any) =>
      tr.source === 'lexin' &&
      tr.translation_type === 'primary' &&
      tr.translation_rank === 1,
  ) as any[]) {
    const senseRank = row.sense_rank ?? 999;
    if (!senseMap.has(senseRank)) {
      senseMap.set(senseRank, { uk: '', en: '' });
    }

    const entry = senseMap.get(senseRank)!;
    if (row.language_code === 'uk' && !entry.uk) entry.uk = row.translation;
    if (row.language_code === 'en' && !entry.en) entry.en = row.translation;
  }

  const allSenses = [...senseMap.entries()]
    .sort(([a], [b]) => a - b)
    .map(([sense_rank, { uk, en }]) => ({ sense_rank, uk, en }))
    .filter((sense) => sense.uk || sense.en)
    .slice(0, 4);

  const definitions: DefinitionRow[] = (translations as any[])
    .filter(
      (row) =>
        row.translation_type === 'definition' && row.language_code === 'en',
    )
    .slice(0, 4)
    .map((row) => ({
      text: row.translation,
      source: row.source || 'wiktionary',
    }));

  // 3. Examples from entity_examples. (query issued above, in parallel.)
  // get_lexeme360_examples_v1 returns only Norwegian (nb) rows, already
  // ranked (rows with a Ukrainian translation first), and has no
  // language_code column. The root shows its own examples only: rows of an
  // expression belong to that expression's card in the carousel.
  const examples: ExampleRow[] = (examplesData ?? [])
    .filter((row: any) => row.expression_id == null && linguisticText(row.example_text))
    .slice(0,3)
    .map((row: any) => ({
      text: normalizeText(row.example_text),
      enrichment_evidence: row.enrichment_evidence,
      translation_uk: row.translation_uk ?? null,
      cefr_level: row.cefr_level ?? null,
      source: row.source ?? null,
    }))
    .filter((row: ExampleRow) => Boolean(row.text));

  // 4. Meaning extensions — Lexeme360 core.
  //
  // Source of truth for 360 carousel:
  //   expression_catalog = registry of all discovered expressions
  //   lexeme_id != null = expression has become a real dictionary lexeme/card
  //   verification_status = 'multi_source' = ready to show to learners
  //
  // We read through a SECURITY DEFINER RPC to avoid RLS issues on internal
  // relation/registry tables and to keep the client query simple.
  // (RPC issued above, in parallel, together with the other independent
  // lookups; readyExpressionsError already logged above.)

  const expressionRows = (readyExpressions ?? []) as any[];

  // The canonical translation RPC covers both lexeme-owned and
  // expression-owned rows, ranking them consistently with reading cards.
  // Examples remain expression-owned; opening a card uses its lexeme_id.
  const targetLexemeIds = expressionRows
    .map((row) => normalizeText(row.lexeme_id))
    .filter(Boolean);

  let relations: RelatedItem[] = [];

  if (targetLexemeIds.length > 0) {
    const targetTranslations: any[] = [];
    const targetExamples: any[] = [];
    // C-1117-06: the AI rows of the expressions themselves (rank 1 and 2), for a second translation of another sense
    const expressionIds = expressionRows.map((row) => normalizeText(row.expression_id)).filter(Boolean);
    const expressionAiRows = (async () => {
      const rows: any[] = [];
      for (let offset = 0; offset < expressionIds.length; offset += 150) {
        const { data: chunk, error } = await supabase.from('entity_translations')
          .select('expression_id, language_code, translation, translation_rank, source')
          .in('expression_id', expressionIds.slice(offset, offset + 150))
          .eq('source', 'ai_fallback').eq('translation_type', 'expression_primary')
          .in('translation_rank', [1, 2]);
        if (error) { console.error('Lexeme360 second translations failed:', error); break; }
        rows.push(...(chunk ?? []));
      }
      return rows;
    })();
    // Both canonical RPCs reject more than 200 IDs. Keep each family page
    // below the limit while preserving the response for every expression.
    for (let offset = 0; offset < targetLexemeIds.length; offset += 150) {
      const ids = targetLexemeIds.slice(offset, offset + 150);
      const [translations, examples] = await Promise.all([
        supabase.rpc('get_canonical_lexeme_translations_v1', {p_lexeme_ids: ids}),
        supabase.rpc('get_lexeme360_examples_v1', {p_lexeme_ids: ids,p_expression_ids:[]}),
      ]);
      if (translations.error) console.error('Lexeme360 relation translations failed:', translations.error);
      if (examples.error) console.error('Lexeme360 relation examples failed:', examples.error);
      targetTranslations.push(...(translations.data ?? []));
      targetExamples.push(...(examples.data ?? []));
    }

    // Canonical translations are keyed by lexeme ID; examples by expression ID.
    const translationMap = new Map<string, { uk: string; en: string }>();
    const exampleMap = new Map<string, {text:string;translationUk:string;evidence:unknown}>();

    for (const ex of targetExamples ?? []) {
      const key = normalizeText((ex as any).lexeme_id);
      const text = normalizeText((ex as any).example_text);
      if (key && text && !exampleMap.has(key)) {
        exampleMap.set(key, {text,translationUk:normalizeText((ex as any).translation_uk),evidence:(ex as any).enrichment_evidence});
      }
    }

    for (const tr of targetTranslations ?? []) {
      const key = normalizeText((tr as any).lexeme_id);
      if (!key) continue;

      if (!translationMap.has(key)) {
        translationMap.set(key, { uk: '', en: '' });
      }

      const entry = translationMap.get(key)!;
      if ((tr as any).language_code === 'uk' && !entry.uk) {
        entry.uk = (tr as any).translation;
      }
      if ((tr as any).language_code === 'en' && !entry.en) {
        entry.en = (tr as any).translation;
      }
    }

    const secondRows = await expressionAiRows;
    relations = expressionRows
      .map((row, index) => {
        // id самого RelatedItem — это lexeme_id (используется для открытия
        // карточки слова и для "добавити до навчання"). Примеры связаны
        // с expression_id, канонические переводы — с lexeme_id.
        const id = normalizeText(row.lexeme_id);
        const expressionKey = normalizeText(row.expression_id);
        const expressionLemma = normalizeText(row.lemma);

        if (!id || !expressionLemma) return null;

        const subtype = normalizeText(row.expression_subtype);

        // ФИКС: реально применяем subtype-allowlist здесь, а не только
        // объявляем его. См. shouldIncludeInLexeme360 выше.
        if (!shouldIncludeInLexeme360(subtype)) return null;

        // ФИКС: отдельная проверка статуса записи, независимая от subtype —
        // см. isDeletedOrObsoleteStatus выше. No-op сейчас (RPC не отдаёт
        // status), но не даст записи с плохим статусом проскочить, если
        // поле появится в будущем без необходимости искать это место снова.
        if (isDeletedOrObsoleteStatus((row as any).status)) return null;

        const translation = translationMap.get(id) ?? { uk: '', en: '' };
        const ownAiRows = secondRows.filter((tr: any) => normalizeText(tr.expression_id) === expressionKey);

        return {
          id,
          lemma: expressionLemma,
          translation_ua: translation.uk,
          translation_en: translation.en,
          translation_ua_2: secondAiTranslation(ownAiRows, 'uk', normalizeText(translation.uk)),
          translation_en_2: secondAiTranslation(ownAiRows, 'en', normalizeText(translation.en)),
          pos: normalizeText(row.pos) || 'expression',
          expressionId: expressionKey,
          example: exampleMap.get(id)?.text || '',
          example_translation_uk: exampleMap.get(id)?.translationUk || '',
          example_evidence: exampleMap.get(id)?.evidence,
          expression_subtype: subtype || 'has_expression',
          relation_type: subtype || 'has_expression',
          confidence: 1,
          importance_level: 'important',
          importance_score: 100 - index,
          frequency_score: 0,
          semantic_shift_score: 100 - index,
          learner_value_score: 100 - index,
          source_system: 'expression_catalog',
          status: 'ready',
          canOpen: true,
          canAdd: true,
          sourceLabel: 'multi_source',
        } as RelatedItem;
      })
      .filter((item): item is RelatedItem => Boolean(item));
  }

  // (RPC issued above, in parallel; candidateExpressionsError already
  // logged above.)
  const linkedIds = [...new Set<string>((candidateExpressions ?? []).map((row: any) =>
    normalizeText(row.lexeme_id)).filter(Boolean))];
  const linkedTiers = new Map<string, ReturnType<typeof normalizeTier>>();
  for (let offset = 0; offset < linkedIds.length; offset += 100) {
    const { data: cards, error } = await supabase.from('lexemes')
      .select('id, verification_tier').eq('dictionary_status', 'active')
      .in('id', linkedIds.slice(offset, offset + 100));
    if (error) throw error;
    for (const card of cards ?? []) {
      if (card.verification_tier && Object.prototype.hasOwnProperty.call(TIER_RANK, card.verification_tier)) {
        linkedTiers.set(card.id, normalizeTier(card.verification_tier));
      }
    }
  }

  const candidateRelations: RelatedItem[] = ((candidateExpressions ?? []) as any[])
    .map((row, index) => {
      const id = normalizeText(row.id);
      const expressionLemma = normalizeText(row.lemma);
      if (!id || !expressionLemma) return null;

      const subtype = normalizeText(row.expression_subtype) || 'ordbokene_sub_article';

      // ФИКС: тот же subtype-фильтр применяется и к candidate-веткам —
      // на случай если появятся явно excluded subtype (collocation,
      // synonym, ...) среди неподтверждённых кандидатов.
      if (!shouldIncludeInLexeme360(subtype)) return null;

      // ФИКС: та же защита по статусу, что и для ready-веток.
      if (isDeletedOrObsoleteStatus((row as any).status)) return null;

      const linkedId = normalizeText(row.lexeme_id);
      const tier = linkedTiers.get(linkedId);
      const confirmed = tier !== undefined && TIER_RANK[tier] >= TIER_RANK.usage_evidence;
      return {
        id: confirmed ? linkedId : `candidate-${id}`,
        accentColor: tier ? TIER_COLORS[tier].dot : undefined,
        lemma: expressionLemma,
        expressionId: id,
        translation_ua: normalizeText(row.translation_uk),
        translation_en: normalizeText(row.translation_en),
        pos: 'expression',
        example: normalizeText(row.example_text),
        example_translation_uk: normalizeText(row.example_translation_uk),
        expression_subtype: subtype,
        relation_type: subtype,
        confidence: 0.35,
        importance_level: 'candidate',
        importance_score: -index,
        frequency_score: 0,
        semantic_shift_score: 0,
        learner_value_score: 0,
        source_system: 'expression_catalog',
        status: confirmed ? 'ready' : 'candidate',
        canOpen: confirmed,
        canAdd: false,
        sourceLabel: normalizeText(row.verification_reason) === 'linked_to_verified_lexeme'
          ? 'Knyttet til verifisert oppslagsord'
          : normalizeText(row.verification_reason) === 'verified'
            ? 'Verifisert'
            : `${subtype === 'naob_expression' ? 'NAOB' : 'Ordbøkene'} · venter på kildeverifisering`,
      } as RelatedItem;
    })
    .filter((item): item is RelatedItem => Boolean(item));

  relations = dedupeRelationsByIdentity([...relations, ...candidateRelations]);

  // C-1117-12 (agreed 17.11.2026): the category of each expression - a proverb is hidden in the family unless the
  // setting "show proverbs" is on, and then shown with its own label
  const categoryIds = [...new Set(relations.map((r) => normalizeText((r as any).expressionId)).filter(Boolean))];
  if (categoryIds.length) {
    // C-1117-13: every expression gets its category (pages of 300, the limit of the read function), in parallel
    const pages: string[][] = [];
    for (let offset = 0; offset < categoryIds.length; offset += 300) pages.push(categoryIds.slice(offset, offset + 300));
    const answers = await Promise.all(pages.map((ids) =>
      supabase.rpc('get_expression_categories_v1', { p_expression_ids: ids })));
    const categories: any[] = [];
    for (const { data, error: categoryError } of answers) {
      if (categoryError) console.error('Lexeme360 expression categories failed:', categoryError);
      categories.push(...((data ?? []) as any[]));
    }
    const categoryById = new Map(categories
      .map((row) => [normalizeText(row.expression_id), normalizeText(row.category)]));
    relations = relations.map((r) => {
      const category = categoryById.get(normalizeText((r as any).expressionId));
      return category ? { ...r, expression_category: category } : r;
    });
  }

  const vf = forms?.verb_forms ?? {};
  const nf = forms?.noun_forms ?? {};
  const af = forms?.adjective_forms ?? {};

  return {
    id: (data as any).id,
    requestedId,
    lemma: (data as any).lemma,
    pos: (data as any).pos,
    translation_ua: ukTranslation,
    translation_en: enTranslation,
    translation_ua_2: secondAiTranslation(translations.filter((row: any) => row.translation_type === 'primary'), 'uk', ukTranslation),
    translation_en_2: secondAiTranslation(translations.filter((row: any) => row.translation_type === 'primary'), 'en', enTranslation),
    translation_no: '',
    cefr_level: (data as any).cefr_level ?? null,
    frequency_rank: (data as any).frequency_rank ?? null,
    frequency_ipm: (data as any).frequency_ipm ?? null,
    all_senses: allSenses.length > 1 ? allSenses : undefined,
    definitions,
    examples,
    grammar: { ...vf, ...nf, ...af },
    formAlternatives: forms?.form_alternatives ?? {},
    hasFormAlternatives: forms?.has_form_alternatives ?? false,
    regularityMarker: forms?.regularity_marker ?? 'unknown',
    relations,
  };
}

// ── UI helpers ───────────────────────────────────────────────────────────────

function CefrBadge({ level }: { level: string }) {
  const color = CEFR_COLORS[level] ?? '#6B7280';

  return (
    <View
      style={[
        styles.cefrBadge,
        {
          backgroundColor: `${color}18`,
          borderColor: `${color}40`,
        },
      ]}
    >
      <Text style={[styles.cefrText, { color }]}>{level}</Text>
    </View>
  );
}

function getFrequencyLabel(
  rank: number,
  lang: AppLanguage,
): { label: string; color: string } {
  if (rank <= 500) {
    return {
      label:
        lang === 'ua'
          ? 'Дуже часто'
          : lang === 'no'
            ? 'Svært vanlig'
            : 'Very common',
      color: '#16A34A',
    };
  }

  if (rank <= 2000) {
    return {
      label:
        lang === 'ua' ? 'Часто' : lang === 'no' ? 'Vanlig' : 'Common',
      color: '#2563EB',
    };
  }

  if (rank <= 5000) {
    return {
      label:
        lang === 'ua' ? 'Знайоме' : lang === 'no' ? 'Kjent' : 'Familiar',
      color: '#D97706',
    };
  }

  return {
    label:
      lang === 'ua' ? 'Рідше' : lang === 'no' ? 'Sjeldnere' : 'Less common',
    color: '#9CA3AF',
  };
}

function FrequencyBadge({ rank, lang }: { rank: number; lang: AppLanguage }) {
  const { label, color } = getFrequencyLabel(rank, lang);

  return (
    <View
      style={[
        styles.freqBadge,
        {
          backgroundColor: `${color}15`,
          borderColor: `${color}35`,
        },
      ]}
    >
      <Text style={[styles.freqRank, { color }]}>#{rank}</Text>
      <Text style={[styles.freqLabel, { color }]}>{label}</Text>
    </View>
  );
}

function getGrammarRows(
  pos: string,
  g: GrammarForms,
  lang: AppLanguage,
): { label: string; value: string }[] {
  const rows: { label: string; value: string }[] = [];
  const safePos = cardPos({ pos }); // D10 16.11.2026 (C-1116-10)

  if (safePos === 'verb') {
    if (g.infinitiv) {
      rows.push({
        label: safeT('infinitive', lang, 'Infinitiv'),
        value: g.infinitiv,
      });
    }
    if (g.presens) {
      rows.push({
        label: safeT('present', lang, 'Presens'),
        value: g.presens,
      });
    }
    if (g.preteritum) {
      rows.push({
        label: safeT('past', lang, 'Preteritum'),
        value: g.preteritum,
      });
    }
    if (g.perfektum) {
      rows.push({
        label: safeT('perfect', lang, 'Perfektum'),
        value: `har ${g.perfektum}`,
      });
    }
    if (g.gruppe) {
      rows.push({
        label: safeT('group', lang, 'Gruppe'),
        value: g.gruppe,
      });
    }
  } else if (safePos === 'noun') {
    if (g.ubest_entall) {
      rows.push({
        label: safeT('indef_sg', lang, 'Ubestemt entall'),
        value: g.ubest_entall,
      });
    }
    if (g.best_entall) {
      rows.push({
        label: safeT('def_sg', lang, 'Bestemt entall'),
        value: g.best_entall,
      });
    }
    if (g.ubest_flertall) {
      rows.push({
        label: safeT('indef_pl', lang, 'Ubestemt flertall'),
        value: g.ubest_flertall,
      });
    }
    if (g.best_flertall) {
      rows.push({
        label: safeT('def_pl', lang, 'Bestemt flertall'),
        value: g.best_flertall,
      });
    }
    if (g.official_gender) {
      rows.push({
        label: safeT('gender', lang, 'Kjønn'),
        value: g.official_gender,
      });
    }
  } else if (safePos === 'adjective') {
    if (g.positiv) {
      rows.push({
        label: safeT('positive', lang, 'Positiv'),
        value: g.positiv,
      });
    }
    if (g.intetkjonn) {
      rows.push({
        label: safeT('neuter', lang, 'Intetkjønn'),
        value: g.intetkjonn,
      });
    }
    if (g.flertall) {
      rows.push({
        label: safeT('plural', lang, 'Flertall'),
        value: g.flertall,
      });
    }
    if (g.komparativ) {
      rows.push({
        label: safeT('comparative', lang, 'Komparativ'),
        value: g.komparativ,
      });
    }
    if (g.superlativ) {
      rows.push({
        label: safeT('superlative', lang, 'Superlativ'),
        value: g.superlativ,
      });
    }
  }

  return rows;
}

function getMeaningExtensions(
  data: Lexeme360Data | null,
  learnedRelationIds: Set<string>,
  showProverbs = false,
) {
  // C-1117-12: proverbs only with the setting on, then labelled as proverbs
  return (data?.relations ?? [])
    .filter((relation) => showProverbs || relation.expression_category !== 'proverb')
    .map((relation) => ({
    ...relation,
    ...(relation.expression_category === 'proverb' ? { relation_type: 'proverb' } : {}),
    lemma: displayLemmaWithInfinitiveMarker(relation.lemma, relation.pos),
    learned: (relation as any).learned || learnedRelationIds.has(relation.id),
  }));
}

function SectionHeader({
  icon,
  title,
  count,
  subtitle,
}: {
  icon: string;
  title: string;
  count?: number | string;
  subtitle?: string;
}) {
  return (
    <View style={styles.sectionHeaderWrap}>
      <View style={styles.sectionHeader}>
        <Text style={styles.sectionIcon}>{icon}</Text>
        {/* C-1119-10 (20.11.2026): title and subtitle shrink to fit instead of being cut; their height is unchanged */}
        <Text style={styles.sectionTitle} numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.7}>{title}</Text>
        {count != null ? <Text style={styles.sectionCount}>{count}</Text> : null}
      </View>

      {/* one line as before (the header height, and so the carousel card, stays as it was); the font shrinks to fit */}
      {subtitle ? <Text style={[styles.sectionSubtitle, { maxHeight: 23 }]} numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.5}>{subtitle}</Text> : null}
    </View>
  );
}

// ── Content ──────────────────────────────────────────────────────────────────

function Lexeme360Content({
  data,
  lemma,
  pos,
  lang,
  loading,
  addingId,
  learnedRelationIds,
  onClose,
  onSelectWord,
  onAddToLearning,
}: {
  data: Lexeme360Data | null;
  lemma: string;
  pos?: string;
  lang: AppLanguage;
  loading: boolean;
  addingId?: string | null;
  learnedRelationIds: Set<string>;
  onClose?: () => void;
  onSelectWord?: (id: string, lemma: string) => void;
  onAddToLearning?: (id: string) => void;
}) {
  const insets = useSafeAreaInsets();
  const { show_proverbs } = useSettingsStore();
  const meaningExtensions = useMemo(
    () => getMeaningExtensions(data, learnedRelationIds, show_proverbs),
    [data, learnedRelationIds, show_proverbs],
  );

  const hasContent = Boolean(data && meaningExtensions.length > 0);
  // C-1119-10: "3 / 15" - the card in view and the cards shown after the level filter
  const [position, setPosition] = useState<{ index: number; total: number } | null>(null);

  const posLabel = data?.pos || pos || '';
  // ФИКС: раньше здесь бралась только внешняя lemma (проп, переданный
  // при открытии — например, "ta til"), хотя pos/cefr/переводы уже
  // правильно приоритизировали data (реальные данные корня, если
  // effectiveId-редирект сработал). Теперь заголовок так же приоритизирует
  // data?.lemma — саму загруженную лексему ("ta"), с тем же fallback на
  // проп, что и у posLabel выше.
  const displayLemma = displayLemmaWithInfinitiveMarker(data?.lemma || lemma, posLabel);
  // Root translations: Ukrainian and English, as on the carousel cards.
  const coreTranslation = data
    ? [...new Set([withSecondTranslation(data.translation_ua, data.translation_ua_2),
        withSecondTranslation(data.translation_en, data.translation_en_2)].filter(Boolean))].join('\n')
      || pickLexemeTranslation(data, lang)
    : '';
  const headerExample = data?.examples?.[0]?.text || '';
  const headerExampleTranslation = normalizeText(data?.examples?.[0]?.translation_uk);

  return (
    <View style={[styles.sheet, { paddingBottom: Math.max(8, insets.bottom) }]}>
      <GlassOverlay material="overlay" shape="sheet" radius={24} />
      <ScrollView style={{ maxHeight: '35%', flexGrow: 0 }} nestedScrollEnabled>
      <View style={styles.header}>
        <View style={styles.headerLeft}>
          <View style={styles.headerTop}>
            <Text style={styles.headerLemma}>{variantTitleNodes(displayLemma, data?.lemma || lemma || '')}</Text>

            {posLabel ? (
              <View style={styles.posBadge}>
                <Text style={styles.posText}>{posLabel}</Text>
              </View>
            ) : null}

            {/* C-1119-07: the display level of C-1119-05 replaces the old cefr_level / frequency_rank badges */}
            {data?.id ? <LevelBadge entityId={data.id} lang={lang} /> : null}
          </View>

          {coreTranslation ? (
            <Text style={styles.headerTranslation} numberOfLines={4}>
              {coreTranslation}
            </Text>
          ) : (
            <Text style={styles.headerSub}>Lexeme 360°</Text>
          )}
        </View>

        {onClose ? (
          <Pressable style={styles.closeBtn} onPress={onClose}>
            <Text style={styles.closeBtnText}>✕</Text>
          </Pressable>
        ) : null}
      </View>

      {headerExample ? (
        <View style={styles.headerExampleBox}>
          <HighlightedExample textStyle={styles.headerExampleText} numberOfLines={2} text={headerExample} phrase={data?.lemma||lemma||""} evidence={data?.examples?.[0]?.enrichment_evidence} />
          {headerExampleTranslation ? (
            <HighlightedExample textStyle={styles.headerExampleTranslation} numberOfLines={2} text={headerExampleTranslation} phrase={data?.translation_ua||""} evidence={data?.examples?.[0]?.enrichment_evidence} language="uk" />
          ) : null}
        </View>
      ) : null}

      </ScrollView>
      <View style={styles.divider} />

      {loading ? (
        <View style={styles.loadingBox}>
          <ActivityIndicator size="large" color="#0EA5E9" />
          <Text style={styles.loadingText}>
            {safeT('loading', lang, 'Loading...')}
          </Text>
        </View>
      ) : !hasContent ? (
        <View style={styles.emptyBox}>
          <Text style={styles.emptyIcon}>🔍</Text>
          <Text style={styles.emptyText}>
            {lang === 'ua'
              ? 'Змін значення ще не знайдено'
              : lang === 'no'
                ? 'Ingen betydningsendringer ennå'
                : 'No meaning extensions yet'}
          </Text>
          <Text style={styles.emptySubtext}>
            {lang === 'ua'
              ? 'Для цього слова ще немає підтверджених виразів, де значення змінюється.'
              : lang === 'no'
                ? 'Det finnes ennå ingen bekreftede uttrykk der betydningen endres.'
                : 'No confirmed expressions where the base meaning changes have been found yet.'}
          </Text>
        </View>
      ) : (
        <View style={[styles.body, { minHeight: 0, paddingHorizontal: 16, paddingTop: 8 }]}>
          <View style={{ flex: 1, minHeight: 0 }}>
            <ScrollView style={{ maxHeight: '22%', flexGrow: 0 }} nestedScrollEnabled>
            <SectionHeader
              icon="🔀"
              title={getMeaningExtensionTitle(lang)}
              subtitle={getMeaningExtensionSubtitle(lang)}
              count={position ? `${position.index + 1} / ${position.total}` : meaningExtensions.length}
            />

            {addingId ? (
              <View style={styles.addingBox}>
                <ActivityIndicator size="small" color="#0EA5E9" />
                <Text style={styles.addingText}>
                  {lang === 'ua'
                    ? 'Додаю до навчання...'
                    : lang === 'no'
                      ? 'Legger til i læring...'
                      : 'Adding to learning...'}
                </Text>
              </View>
            ) : null}

            </ScrollView>
            <Lexeme360Carousel
              fillAvailable
              pinActions
              compactFooter
              highlightExamples
              hideTitle
              items={meaningExtensions}
              lang={lang}
              highlightId={data?.requestedId ?? data?.id}
              onSelect={(id, nextLemma) => {
                onClose?.();
                onSelectWord?.(id, nextLemma);
              }}
              onAdd={onAddToLearning}
              onPositionChange={(index, total) => setPosition((p) => p && p.index === index && p.total === total ? p : { index, total })}
            />
          </View>
        </View>
      )}
    </View>
  );
}

// ── Public components ────────────────────────────────────────────────────────

// D10 15.10.2026 (agreed): the 360 family is shown only for verbs (and
// expression cards), as originally intended: a verb whose meaning shifts in
// its expressions (ta -> ta opp, ta seg av). Expressions of nouns and
// adjectives stay in the database as ordinary expressions. Display only:
// bindings and data are not changed. A card without a part of speech keeps
// the previous behaviour.
// C-1118-06 (18.11.2026): NOUNS too. Since C-1117-11 (17.11) / C-1118-05 (18.11) the server builds the 360 family of a
// noun (expressions of its own dictionary article; proverbs are their own category, shown only with the setting
// "show proverbs"), and the icon follows lexeme360_available / lexeme360_display_relation_count from the server.
// This check hid the family of every noun in reading and training (hånd: 103 ready expressions, no icon).
export function isLexeme360RootPos(pos?: string | null): boolean {
  const value = String(pos ?? '').trim().toLowerCase();
  if (!value) return true;
  // C-1201-18: adjectives have a family 360 too (server: d10_family_member_ok_v1)
  return value === 'verb' || value === 'noun' || value === 'adjective' || value === 'expression' || /^verb([_\s-]|$)/.test(value);
}

type Props = {
  renderTrigger?: (onPress: () => void) => React.ReactNode;
  lexemeId: string;
  lemma: string;
  pos?: string;
  lang?: AppLanguage | string | null;
  isUa?: boolean;
  onSelectWord?: (id: string, lemma: string) => void;
  externalVisible?: boolean;
  onOpenRequest?: () => void;
  onCloseRequest?: () => void;
};

export function Lexeme360(props: Props) {
  if (!isLexeme360RootPos(props.pos)) return null;
  return <Lexeme360Main {...props} />;
}

function Lexeme360Main({
  lexemeId,
  lemma,
  pos,
  lang = 'en',
  isUa: isUaLegacy,
  onSelectWord,
  externalVisible,
  onOpenRequest,
  onCloseRequest,
  renderTrigger,
}: Props) {
  const { preferred_user } = useSettingsStore();
  const uiLang = resolveLang(lang, isUaLegacy);

  const [internalVisible, setInternalVisible] = useState(false);
  const [data, setData] = useState<Lexeme360Data | null>(null);
  const [rootOptions, setRootOptions] = useState<RootOption[]>([]);
  const [loading, setLoading] = useState(false);
  const [addingId, setAddingId] = useState<string | null>(null);
  const [learnedRelationIds, setLearnedRelationIds] = useState<Set<string>>(
    new Set(),
  );

  // ФИКС: Lexeme360 не размонтируется между карточками тренировки
  // (TrainingMeta рендерит его без key, привязанного к слову), поэтому
  // при смене lexemeId старое `data` оставалось в состоянии. open() ниже
  // проверяет `if (data || loading) return` и, видя непустой data от
  // ПРЕДЫДУЩЕГО слова, просто показывал его повторно вместо нового
  // запроса — отсюда "чужой кандидат" или "пусто" на новом слове.
  // Sheet-версия ниже (Lexeme360Sheet) уже делает такой сброс через
  // useEffect([lexemeId]) — здесь его не было. Правильное семейство и
  // так уже точно известно на сервере (lexeme360_available /
  // lexeme360_display_relation_count материализованы заранее); этот
  // эффект лишь гарантирует, что при открытии НОВОГО слова будет сделан
  // свежий (лёгкий, по индексу) запрос вместо показа чужого кэша.
  useEffect(() => {
    setData(null);
    setRootOptions([]);
    setLearnedRelationIds(new Set());
  }, [lexemeId]);

  const visible = externalVisible !== undefined ? externalVisible : internalVisible;

  const setVisible = (value: boolean) => {
    if (externalVisible !== undefined) {
      value ? onOpenRequest?.() : onCloseRequest?.();
    } else {
      setInternalVisible(value);
    }
  };

  async function loadRoot(rootId:string) {
    setLoading(true);
    try {setData(await fetchLexeme360(rootId,lexemeId));setRootOptions([]);}
    catch (error) {console.error('Lexeme360 root load failed:',error);}
    finally {setLoading(false);}
  }

  async function open() {
    setVisible(true);
    if (loading) return;
    setData(null);
    setRootOptions([]);
    setLoading(true);
    try {
      const options=await getRootOptions(lexemeId);
      if (options.length>1) {setRootOptions(options);return;}
      setData(await fetchLexeme360(options[0]?.root_lexeme_id ?? lexemeId,lexemeId));
    } catch (error) {
      console.error('Lexeme360 open failed:',error);
    } finally {setLoading(false);}
  }

  async function addRelationToLearning(id: string) {
    try {
      if (!id || addingId || learnedRelationIds.has(id)) return;

      setAddingId(id);

      await addLexemeToLearningFromSupabase({
        preferred_user,
        lexemeId: id,
      });

      setLearnedRelationIds((prev) => {
        const next = new Set(prev);
        next.add(id);
        return next;
      });
    } catch (err) {
      console.error('Lexeme360 add relation error:', err);
    } finally {
      setAddingId(null);
    }
  }

  return (
    <>
      {renderTrigger ? renderTrigger(open) : (
        <TouchableOpacity style={styles.trigger} onPress={open} activeOpacity={0.7}>
          <Text style={styles.triggerText}>🧠 360°</Text>
        </TouchableOpacity>
      )}

      <Modal
        visible={visible}
        transparent
        animationType="slide"
        onRequestClose={() => setVisible(false)}
        statusBarTranslucent
      >
        <Pressable style={styles.overlay} onPress={() => setVisible(false)}>
          <Pressable
            style={styles.modalSheetWrapper}
            onPress={(event) => event.stopPropagation()}
          >
            {rootOptions.length>1 ? <RootOptions items={rootOptions} onChoose={(id)=>{void loadRoot(id);}} onClose={()=>setVisible(false)}/> : <Lexeme360Content
              data={data}
              lemma={lemma}
              pos={pos}
              lang={uiLang}
              loading={loading}
              addingId={addingId}
              learnedRelationIds={learnedRelationIds}
              onClose={() => setVisible(false)}
              onSelectWord={onSelectWord}
              onAddToLearning={addRelationToLearning}
            />}
          </Pressable>
        </Pressable>
      </Modal>
    </>
  );
}

type RootOption = {root_lexeme_id:string;lemma:string;pos:string;article_id?:string|null};

async function getRootOptions(entryId:string):Promise<RootOption[]> {
  const {data,error}=await supabase.rpc('get_lexeme360_root_options_v1', {p_lexeme_id:entryId});
  if (error) throw error;
  return (data ?? []) as RootOption[];
}

function RootOptions({items,onChoose,onClose}:{items:RootOption[];onChoose:(id:string)=>void;onClose?:()=>void}) {
  return <View style={styles.sheet}>
    <Text style={styles.headerLemma}>Velg ordbokartikkel</Text>
    {onClose ? <Pressable onPress={onClose}><Text style={styles.closeBtnText}>✕</Text></Pressable> : null}
    {items.map(item=><Pressable key={item.root_lexeme_id} style={styles.section}
      onPress={()=>onChoose(item.root_lexeme_id)}>
      <Text style={styles.headerTranslation}>
        {item.lemma} · {item.pos}{item.article_id ? ` · ${item.article_id}` : ''}
      </Text>
    </Pressable>)}
  </View>;
}

type SheetProps = {
  lexemeId: string;
  lemma: string;
  pos?: string;
  lang?: AppLanguage | string | null;
  isUa?: boolean;
  onSelectWord?: (id: string, lemma: string) => void;
  onClose?: () => void;
};

export function Lexeme360Sheet(props: SheetProps) {
  if (!isLexeme360RootPos(props.pos)) return null;
  return <Lexeme360SheetContent {...props} />;
}

function Lexeme360SheetContent({
  lexemeId,
  lemma,
  pos,
  lang = 'en',
  isUa: isUaLegacy,
  onSelectWord,
  onClose,
}: SheetProps) {
  const { preferred_user } = useSettingsStore();
  const uiLang = resolveLang(lang, isUaLegacy);

  const [data, setData] = useState<Lexeme360Data | null>(null);
  const [rootOptions, setRootOptions] = useState<RootOption[]>([]);
  const [loading, setLoading] = useState(false);
  const [addingId, setAddingId] = useState<string | null>(null);
  const [learnedRelationIds, setLearnedRelationIds] = useState<Set<string>>(
    new Set(),
  );

  useEffect(() => {
    if (!lexemeId) return;

    let mounted = true;

    setLoading(true);

    setData(null);setRootOptions([]);
    getRootOptions(lexemeId).then(async (options)=>{
      if (!mounted) return;
      if (options.length>1) {setRootOptions(options);return;}
      setData(await fetchLexeme360(options[0]?.root_lexeme_id ?? lexemeId,lexemeId));
    })
      .catch((error)=>{if(mounted)console.error('Lexeme360 sheet load failed:',error);})
      .finally(() => {
        if (mounted) setLoading(false);
      });

    return () => {
      mounted = false;
    };
  }, [lexemeId]);

  async function chooseRoot(rootId:string) {
    setLoading(true);
    try {setData(await fetchLexeme360(rootId,lexemeId));setRootOptions([]);}
    catch (error) {console.error('Lexeme360 sheet root failed:',error);}
    finally {setLoading(false);}
  }

  async function addRelationToLearning(id: string) {
    try {
      if (!id || addingId || learnedRelationIds.has(id)) return;

      setAddingId(id);

      await addLexemeToLearningFromSupabase({
        preferred_user,
        lexemeId: id,
      });

      setLearnedRelationIds((prev) => {
        const next = new Set(prev);
        next.add(id);
        return next;
      });
    } catch (err) {
      console.error('Lexeme360Sheet add relation error:', err);
    } finally {
      setAddingId(null);
    }
  }

  return rootOptions.length>1 ? (
    <RootOptions items={rootOptions} onChoose={(id)=>{void chooseRoot(id);}} onClose={onClose}/>
  ) : (
    <Lexeme360Content
      data={data}
      lemma={lemma}
      pos={pos}
      lang={uiLang}
      loading={loading}
      addingId={addingId}
      learnedRelationIds={learnedRelationIds}
      onClose={onClose}
      onSelectWord={onSelectWord}
      onAddToLearning={addRelationToLearning}
    />
  );
}

// ── Styles ───────────────────────────────────────────────────────────────────

const styles = StyleSheet.create({
  trigger: {
    backgroundColor: '#EEF2FF',
    borderRadius: 20,
    paddingHorizontal: 12,
    paddingVertical: 6,
    alignSelf: 'flex-start',
  },
  triggerText: {
    fontSize: 13,
    fontWeight: '700',
    color: '#3730A3',
  },
  overlay: {
    flex: 1,
    backgroundColor: 'rgba(0,0,0,0.5)',
    justifyContent: 'flex-end',
  },
  modalSheetWrapper: {
    height: '95%',
  },
  sheet: {
    backgroundColor: 'transparent',
    borderTopLeftRadius: 24,
    borderTopRightRadius: 24,
    height: '100%',
    overflow: 'hidden',
  },
  header: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    justifyContent: 'space-between',
    padding: 16,
    paddingBottom: 10,
  },
  headerLeft: {
    flex: 1,
  },
  headerTop: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    flexWrap: 'wrap',
  },
  headerLemma: {
    fontSize: 26,
    fontWeight: '900',
    color: '#111827',
  },
  posBadge: {
    backgroundColor: '#F1EFE8',
    borderRadius: 8,
    paddingHorizontal: 8,
    paddingVertical: 3,
  },
  posText: {
    fontSize: 12,
    fontWeight: '700',
    color: '#888780',
    textTransform: 'uppercase',
    letterSpacing: 0.5,
  },
  cefrBadge: {
    borderRadius: 8,
    borderWidth: 1,
    paddingHorizontal: 7,
    paddingVertical: 3,
  },
  cefrText: {
    fontSize: 12,
    fontWeight: '800',
    letterSpacing: 0.5,
  },
  freqBadge: {
    borderRadius: 8,
    borderWidth: 1,
    paddingHorizontal: 7,
    paddingVertical: 3,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 3,
  },
  freqRank: {
    fontSize: 11,
    fontWeight: '800',
  },
  freqLabel: {
    fontSize: 10,
    fontWeight: '600',
  },
  headerTranslation: {
    fontSize: 15,
    fontWeight: '700',
    color: '#0EA5E9',
    marginTop: 4,
  },
  headerSub: {
    fontSize: 13,
    color: '#9CA3AF',
    marginTop: 4,
  },
  headerExampleBox: {
    marginHorizontal: 20,
    marginBottom: 14,
    backgroundColor: '#F8FAFC',
    borderRadius: 14,
    paddingHorizontal: 14,
    paddingVertical: 10,
    borderLeftWidth: 3,
    borderLeftColor: '#0EA5E9',
  },
  headerExampleText: {
    fontSize: 14,
    lineHeight: 20,
    fontWeight: '700',
    color: '#374151',
    fontStyle: 'italic',
  },
  headerExampleTranslation: {
    fontSize: 13,
    lineHeight: 19,
    color: '#6B7280',
    marginTop: 4,
  },
  closeBtn: {
    width: 34,
    height: 34,
    borderRadius: 17,
    backgroundColor: '#F3F4F6',
    alignItems: 'center',
    justifyContent: 'center',
    marginLeft: 12,
  },
  closeBtnText: {
    fontSize: 15,
    color: '#374151',
    fontWeight: '700',
  },
  divider: {
    height: 0.5,
    backgroundColor: '#E5E7EB',
  },
  loadingBox: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 14,
  },
  loadingText: {
    fontSize: 15,
    color: '#9CA3AF',
    fontWeight: '600',
  },
  emptyBox: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: 32,
    gap: 10,
  },
  emptyIcon: {
    fontSize: 40,
  },
  emptyText: {
    fontSize: 17,
    fontWeight: '800',
    color: '#374151',
    textAlign: 'center',
  },
  emptySubtext: {
    fontSize: 14,
    color: '#9CA3AF',
    textAlign: 'center',
    lineHeight: 20,
  },
  body: {
    flex: 1,
  },
  bodyContent: {
    padding: 16,
    paddingBottom: 24,
  },
  section: {
    marginBottom: 8,
  },
  sectionHeaderWrap: {
    marginBottom: 10,
  },
  sectionHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  sectionIcon: {
    fontSize: 15,
    width: 22,
    textAlign: 'center',
  },
  sectionTitle: {
    fontSize: 13,
    fontWeight: '800',
    color: '#374151',
    textTransform: 'uppercase',
    letterSpacing: 0.5,
    flex: 1,
  },
  sectionCount: {
    fontSize: 13,
    fontWeight: '700',
    color: '#9CA3AF',
  },
  sectionSubtitle: {
    marginLeft: 28,
    marginTop: 3,
    fontSize: 12,
    lineHeight: 17,
    color: '#9CA3AF',
    fontWeight: '600',
  },
  addingBox: {
    backgroundColor: '#EFF6FF',
    borderRadius: 14,
    paddingHorizontal: 12,
    paddingVertical: 10,
    marginBottom: 12,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
  },
  addingText: {
    fontSize: 13,
    fontWeight: '800',
    color: '#0369A1',
  },
  senseRow: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    gap: 10,
    marginBottom: 8,
  },
  senseNumber: {
    width: 22,
    height: 22,
    borderRadius: 11,
    backgroundColor: '#EEF2FF',
    alignItems: 'center',
    justifyContent: 'center',
    marginTop: 1,
  },
  senseNumberText: {
    fontSize: 12,
    fontWeight: '800',
    color: '#3730A3',
  },
  senseContent: {
    flex: 1,
  },
  senseUk: {
    fontSize: 15,
    fontWeight: '700',
    color: '#111827',
  },
  senseEn: {
    fontSize: 13,
    color: '#6B7280',
    marginTop: 1,
  },
  grammarGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: 8,
  },
  grammarCell: {
    backgroundColor: '#F8FAFC',
    borderRadius: 10,
    paddingHorizontal: 12,
    paddingVertical: 8,
    minWidth: '45%',
    flex: 1,
  },
  grammarLabel: {
    fontSize: 11,
    fontWeight: '700',
    color: '#9CA3AF',
    textTransform: 'uppercase',
    letterSpacing: 0.3,
    marginBottom: 3,
  },
  grammarValue: {
    fontSize: 16,
    fontWeight: '800',
    color: '#111827',
  },
  exampleBox: {
    backgroundColor: '#F8FAFC',
    borderRadius: 12,
    padding: 14,
    borderLeftWidth: 3,
    borderLeftColor: '#0EA5E9',
    marginBottom: 8,
  },
  exampleText: {
    fontSize: 15,
    fontWeight: '600',
    color: '#374151',
    lineHeight: 22,
    fontStyle: 'italic',
  },
  exampleTranslation: {
    marginTop: 6,
    fontSize: 13,
    color: '#6B7280',
    lineHeight: 19,
  },
  defRow: {
    flexDirection: 'row',
    gap: 10,
    marginBottom: 8,
    alignItems: 'flex-start',
  },
  defNumber: {
    fontSize: 13,
    fontWeight: '800',
    color: '#9CA3AF',
    width: 18,
    marginTop: 1,
  },
  defText: {
    flex: 1,
    fontSize: 14,
    color: '#374151',
    lineHeight: 20,
    fontStyle: 'italic',
  },
});
