import { useSettingsStore } from '@/store/settingsStore';
import { canTrainCard, trainingAdmissionFilter } from './referenceTrainingPolicy';
import { selectNorwegianExample } from '../supabase/functions/_shared/example-evidence';
import { lexemeLookupKeys, canonicalExpressionLookup, resolveLookupCardIds } from './lexemeLookupKeys';
import { supabase } from './supabase';
import { getCurrentUserId } from '@/store/authStore';
import { getCachedServerRating } from './serverStars';
import { loadCardHelp, getCachedCardHelp } from './cardHelp';
import { getCachedDefinitionRows } from './definitionHint';
import { fetchFormsMap, type FormsBundle } from './formReadModel';
import { buildV2Bundles, type V2FormRow } from './formReadModelCore';

// ============================================================
// LEXEME SELECT
// ============================================================

// ФИКС: добавлено relations_count. Колонка уже существует в lexemes и
// реально заполняется (подтверждено: "ta" → 15), но не запрашивалась
// здесь — из-за этого trainingEngine.hasRelations(w) всегда получала
// w.relations_count === undefined и иконка режима 360° никогда не
// показывалась в тренировке, независимо от того, сколько реальных связей
// было в expression_catalog/lexeme_relations.
// Legacy embedded form relations were removed from this lexeme query.
// Forms come from the single configured adapter in formReadModel.ts.
// V2 reads only canonical lexeme_form_display_v2; legacy remains an explicit
// temporary mode and is never mixed into a V2 request.
const LEXEME_SELECT = `
  id, lemma, pos, display_form, homograph_key,
  dictionary_status, dictionary_exclusion_reason, is_learning_lexeme,
  notes, cefr, status,
  frequency_rank, frequency_level, frequency_source, frequency_note,
  relations_count,
  homonym_card_count,
  homonym_card_ids,
  lexeme360_root_lemma,
  lexeme360_ready_count,
  lexeme360_candidate_count,
  lexeme360_display_relation_count,
  lexeme360_available,
  synonyms,
  verification, verification_tier, verification_status, source_verified,
  verification_evidence, source, enrichment_status, enrichment_error,
  expression_data (
    expression_subtype
  )
`;

// ============================================================
// Types
// ============================================================

type StudySet = 'all' | 'new' | 'weak' | 'due';

type LearningSettings = {
  preferred_user?:  string;
  category_filter?: string;
  study_set?:       string;
  daily_limit?:     number;
  train_reference_words?: boolean;
};

type SrsPrevious = {
  interval_days?:        number | null;
  repetitions?:          number | null;
  lapses?:               number | null;
  stability?:            number | null;
  difficulty_val?:       number | null;
  queue_score?:          number | null;
  memory_status?:        string | null;
  memory_score?:         number | null;
  priority_score?:       number | null;
  weak_score?:           number | null;
  recognition_score?:    number | null;
  production_score?:     number | null;
  personal_hits?:        number | null;
  review_interval_days?: number | null;
  next_due_at?:          string | null;
  last_reviewed_at?:     string | null;
};

// ============================================================
// Map lexeme row → app format
// ============================================================

type CanonicalTranslations = { ua: string; en: string };

function mapLexemeRow(
  item: any,
  forms?: FormsBundle,
  translations?: CanonicalTranslations,
  example?: any,
) {
  if (!item) return null;

  const vf = forms?.verb_forms      || {};
  const nf = forms?.noun_forms      || {};
  const af = forms?.adjective_forms || {};
  const ed = item.expression_data?.[0] || {};

  const pos = item.pos || '';
  let category = pos;
  if (pos === 'noun') {
    const gender = nf.official_gender || '';
    if (gender === 'feminine')       category = 'noun_feminine';
    else if (gender === 'neuter')    category = 'noun_neuter';
    else                             category = 'noun_masculine';
  }

  return {
    id:       item.id,
    word:     item.display_form || item.lemma,
    display_form: item.display_form || '',
    lemma:    item.lemma,
    // D10 stage D (R9): '' = main card, 'II'/'III' = second card of the same lemma and POS.
    homograph_key: item.homograph_key || '',
    pos,
    type:     category,
    category,
    ua:       translations?.ua || '',
    en:       translations?.en || '',
    example: example?.example_text || '',
    example_translation_uk: example?.translation_uk || '',
    example_source: example?.source || null,
    example_evidence: example?.enrichment_evidence || null,
    notes:    item.notes          || '',
    cefr:     item.cefr           || '',
    frequency_rank:   item.frequency_rank   ?? null,
    frequency_level:  item.frequency_level  || '',
    frequency_source: item.frequency_source || '',
    frequency_note:   item.frequency_note   || '',
    // ФИКС: пробрасываем relations_count из БД в объект, который реально
    // видит trainingEngine.hasRelations(w) — само поле уже запрашивается
    // выше (LEXEME_SELECT), но терялось именно на этом шаге маппинга.
    relations_count: item.relations_count ?? 0,
    homonym_card_count: Number(item.homonym_card_count ?? 0),
    homonym_card_ids: item.homonym_card_ids ?? [],
    // Materialized by the expression_catalog trigger; no client family probe.
    lexeme360_root_lemma: item.lexeme360_root_lemma || null,
    lexeme360_ready_count: Number(item.lexeme360_ready_count ?? 0),
    lexeme360_candidate_count: Number(item.lexeme360_candidate_count ?? 0),
    lexeme360_display_relation_count: Number(
      item.lexeme360_display_relation_count ?? 0,
    ),
    lexeme360_available: item.lexeme360_available === true,
    status:   item.status         || 'New',
    source:   item.source         || '',
    dictionary_status: item.dictionary_status || 'active',
    dictionary_exclusion_reason: item.dictionary_exclusion_reason || null,
    is_learning_lexeme: item.is_learning_lexeme !== false,
    // verification fields
    verification:          item.verification          || '',
    verification_tier:     item.verification_tier     || null,
    verification_status:   item.verification_status   || null,
    source_verified:       item.source_verified       || null,
    verification_evidence: item.verification_evidence || null,
    srs:           item.srs || null,
    memoryStatus:  item.srs?.memory_status  || null,
    memoryScore:   item.srs?.memory_score   || 0,
    priorityScore: item.srs?.priority_score || 0,
    weakScore:     item.srs?.weak_score     || 0,
    personalHits:  item.srs?.personal_hits  || 0,
    f1: vf.presens        || af.intetkjonn    || nf.best_entall    || '',
    f2: vf.preteritum     || af.flertall      || nf.ubest_flertall || '',
    f3: vf.perfektum      || af.komparativ    || nf.best_flertall  || '',
    f4: af.superlativ     || '',
    f5: af.best_superlativ || '',
    expression_subtype: vf.expression_subtype || ed.expression_subtype || '',
    base_verb:          vf.base_verb          || '',
    particle:           vf.particle           || '',
    // ФИКС: было захардкожено synonyms: [] — приложение никогда не могло
    // увидеть ни одной из связей, собранных naob-synonym-resolver в
    // authoritative_semantic_relations (мост sync_lexeme_synonym_column
    // теперь пишет их в lexemes.synonyms, запрошено выше в LEXEME_SELECT).
    // Каждый элемент: { text, resolved, target_entity_type, target_entity_id, confidence, source }.
    synonyms:           item.synonyms || [],
    // Compatibility objects and complete arrays come from the single
    // configured read model. V2 never falls back to legacy within a request.
    verb_forms:       forms?.verb_forms      || null,
    noun_forms:       forms?.noun_forms      || null,
    adjective_forms:  forms?.adjective_forms || null,
    form_primary: forms?.form_primary || {},
    form_alternatives: forms?.form_alternatives || {},
    accepted_articles: forms?.accepted_articles || [],
    has_form_alternatives: forms?.has_form_alternatives || false,
    regularity_marker: forms?.regularity_marker || 'unknown',
    forms_read_model: forms?.forms_read_model || null,
    isCompound: forms?.is_compound ?? false,
    compoundParts: forms?.compound_parts ?? [],
    headword: forms?.headword ?? null,
    morphologySourceLemma: forms?.morphology_source_lemma ?? null,
    // D10 15.10.2026: forms built from the head of a compound (shown with "≈").
    formsByHead: forms?.forms_by_head ?? false,
    // D10 16.10.2026: forms from the NAOB article (shown with "NAOB").
    formsSource: forms?.forms_source ?? null,
    // D10 26.10.2026: forms built by us from the NAOB forms (shown with "≈").
    derivedFormKeys: forms?.derived_form_keys ?? [],
    // D10 27.10.2026: indeclinable word (ubøyelig), shown in the card.
    indeclinable: forms?.indeclinable ?? false,
  };
}

async function fetchExampleMap(ids: string[]): Promise<Map<string,any>> {
  const selected=new Map<string,any>();
  const unique=[...new Set(ids)];
  for(let offset=0;offset<unique.length;offset+=100){
    const chunk=unique.slice(offset,offset+100);
    const {data,error}=await supabase.rpc('get_canonical_lexeme_examples_v1',{p_lexeme_ids:chunk});
    if(error) throw new Error(`Could not load Norwegian examples: ${error.message}`);
    for(const row of data??[]){
      const id=String(row.lexeme_id??'');
      if(!chunk.includes(id)) throw new Error('Example RPC returned an unrelated lexeme');
      if(selected.has(id)) continue;
      const valid=selectNorwegianExample([row]);
      if(valid) selected.set(id,valid);
    }
  }
  return selected;
}

async function fetchHomonymCards(ids: string[]) {
  const data: any[] = [];
  for (let offset = 0; offset < ids.length; offset += 200) {
    const { data: rows, error } = await supabase.rpc('get_homonym_cards_v1', { p_ids: ids.slice(offset, offset + 200) });
    if (error) throw error;
    data.push(...(rows ?? []));
  }
  return { data, error: null };
}

// Fetch morphology once for the batch through exactly one configured model.
async function mapLexemeRows(rows: any[]) {
  const batchStarted=Date.now();
  const validRows = (rows || []).filter(Boolean);
  const lexemeIds = validRows.map((r) => r.id).filter(Boolean);
  const homonymIds = [...new Set<string>(validRows.flatMap(r => r.homonym_card_ids ?? []))];
  const timed=<T>(stage:string,request:PromiseLike<T>):Promise<T>=>Promise.resolve(request).then(value=>{
    console.info('[card-load]',{stage,elapsed_ms:Date.now()-batchStarted,cards:lexemeIds.length});
    return value;
  });

  const [formsState, translationState, exampleState, approxState, unconfirmedState, homonymState, expressionCategoryState] = await Promise.allSettled([
    timed('forms',fetchFormsMap(lexemeIds)),
    timed('translations',lexemeIds.length > 0
      ? supabase.rpc('get_canonical_lexeme_translations_v1', {
          p_lexeme_ids: lexemeIds,
        })
      : Promise.resolve({ data: [], error: null } as any)),
    timed('examples',fetchExampleMap(lexemeIds)),
    // D10 15.10.2026: languages whose translation is only an AI translation
    // without an Ordbøkene article (shown with "≈"). A failure only hides the mark.
    timed('translation_marks',lexemeIds.length > 0
      ? supabase.rpc('get_lexeme_translation_approx_v1', { p_lexeme_ids: lexemeIds })
      : Promise.resolve({ data: [], error: null } as any)),
    // C-1216-13: an old AI translation the review did not confirm: marked on the card, not trained
    timed('translation_unconfirmed',lexemeIds.length > 0
      ? supabase.rpc('get_lexeme_translation_unconfirmed_v1', { p_lexeme_ids: lexemeIds })
      : Promise.resolve({ data: [], error: null } as any)),
    timed('homonyms',fetchHomonymCards(homonymIds)),
    // D10 10.11.2026 (D10_expression_category_label_v2): category of expression
    // cards (expression_catalog.category). A failure only falls back to the old label.
    timed('expression_categories',validRows.some((r) => r.pos === 'expression')
      ? supabase.rpc('get_expression_card_categories_v1', {
          p_lexeme_ids: validRows.filter((r) => r.pos === 'expression').map((r) => r.id),
        })
      : Promise.resolve({ data: [], error: null } as any)),
    timed('verification_help', loadCardHelp(lexemeIds, true)),
  ]);

  const formsMap = formsState.status === 'fulfilled'
    ? formsState.value : new Map<string, FormsBundle>();
  const translationResult = translationState.status === 'fulfilled'
    ? translationState.value : { data: [], error: translationState.reason } as any;
  const exampleMap = exampleState.status === 'fulfilled'
    ? exampleState.value : new Map<string, any>();
  if (formsState.status === 'rejected') console.error('Canonical forms load failed:', formsState.reason);
  if (translationResult.error) console.error('Canonical translations load failed:', translationResult.error);
  if (exampleState.status === 'rejected') console.error('Canonical examples load failed:', exampleState.reason);

  const translationMap = new Map<string, CanonicalTranslations>();
  for (const row of translationResult.data || []) {
    const lexemeId = String(row.lexeme_id || '');
    if (!lexemeId) continue;

    const current = translationMap.get(lexemeId) || { ua: '', en: '' };
    if (row.language_code === 'uk') current.ua = String(row.translation || '').trim();
    if (row.language_code === 'en') current.en = String(row.translation || '').trim();
    translationMap.set(lexemeId, current);
  }

  const approxResult = approxState.status === 'fulfilled'
    ? approxState.value : { data: [], error: approxState.reason } as any;
  if (approxResult.error) console.error('Translation approx marks load failed:', approxResult.error);
  const approx = new Set<string>();
  for (const row of approxResult.data || []) {
    if (row?.lexeme_id && row?.language_code) approx.add(`${row.lexeme_id}:${row.language_code}`);
  }

  const unconfirmedResult = unconfirmedState.status === 'fulfilled'
    ? unconfirmedState.value : { data: [], error: unconfirmedState.reason } as any;
  if (unconfirmedResult.error) console.error('Unconfirmed translation marks load failed:', unconfirmedResult.error);
  const unconfirmed = new Set<string>((unconfirmedResult.data || []).map((row: any) => String(row?.lexeme_id || '')));

  const expressionCategoryResult = expressionCategoryState.status === 'fulfilled'
    ? expressionCategoryState.value : { data: [], error: expressionCategoryState.reason } as any;
  if (expressionCategoryResult.error) console.error('Expression categories load failed:', expressionCategoryResult.error);
  const expressionCategories = new Map<string, string>();
  for (const row of expressionCategoryResult.data || []) {
    if (row?.lexeme_id && row?.category) expressionCategories.set(String(row.lexeme_id), String(row.category));
  }

  return validRows
    .map((row) => {
      const mapped: any = mapLexemeRow(row, formsMap.get(row.id), translationMap.get(row.id), exampleMap.get(row.id));
      mapped.homonyms = homonymState.status === 'fulfilled' && !homonymState.value.error
        ? (homonymState.value.data ?? []).filter((h: any) => (row.homonym_card_ids ?? []).includes(h.id))
        : undefined;
      if (mapped) {
        mapped.card_help = getCachedCardHelp(row.id) ?? null;
        mapped.server_rating = getCachedServerRating(row.id) ?? null;
        mapped.definition_rows = getCachedDefinitionRows(row.id) ?? null;
        mapped.ua_approx = approx.has(`${row.id}:uk`);
        mapped.en_approx = approx.has(`${row.id}:en`);
        mapped.translation_unconfirmed = unconfirmed.has(String(row.id));
        mapped.expression_category = expressionCategories.get(row.id) || '';
      }
      return mapped;
    })
    .filter(Boolean);
}

function normalizeLexemeSearchKey(value: string) {
  return String(value || '')
    .toLowerCase()
    .replace(/[.,!?;:()"«»""''\[\]{}]/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

function expressionLemmaFromCandidate(candidate: any) {
  return String(
    candidate?.lemma ||
    candidate?.word  ||
    candidate?.text  ||
    ''
  ).trim();
}

function candidateFrequencyLevel(candidate: any) {
  const raw = String(candidate?.frequency_level || '').toLowerCase().trim();
  if (['high', 'medium', 'low', 'rare'].includes(raw)) return raw;
  return '';
}

// ============================================================
// Attach SRS meta
// ============================================================

function attachSrsMetaToLexemeRows(rows: any[], includeReference = false) {
  return (rows || [])
    .map((item: any) => {
      if (!item?.lexemes) return null;
      if (!canTrainCard(item.lexemes, includeReference)) return null;
      return {
        ...item.lexemes,
        srs: {
          next_due_at:          item.next_due_at    || null,
          queue_score:          item.queue_score    || 0,
          priority_score:       item.priority_score || 0,
          weak_score:           item.weak_score     || 0,
          memory_status:        item.memory_status  || 'active',
          memory_score:         item.memory_score   || 0,
          personal_hits:        item.personal_hits  || 0,
          repetitions:          item.repetitions    || 0,
          lapses:               item.lapses         || 0,
          difficulty:           item.difficulty_val || 5,
          last_seen_in_reading: item.last_seen_in_reading || null,
        },
      };
    })
    .filter(Boolean);
}

// ============================================================
// Category filter
// ============================================================

function applyCategoryFilterToQuery(query: any, categoryFilter: string) {
  if (categoryFilter === 'verbs')       return query.eq('pos', 'verb');
  if (categoryFilter === 'nouns')       return query.eq('pos', 'noun');
  if (categoryFilter === 'adjectives')  return query.eq('pos', 'adjective');
  if (categoryFilter === 'adverbs')     return query.eq('pos', 'adverb');
  if (categoryFilter === 'expressions') return query.eq('pos', 'expression');
  return query;
}

function matchesCategoryFilter(item: any, categoryFilter: string) {
  if (categoryFilter === 'all') return true;
  const pos = item?.pos || item?.type || item?.category || '';
  if (categoryFilter === 'verbs')       return pos === 'verb';
  if (categoryFilter === 'nouns')       return pos === 'noun';
  if (categoryFilter === 'adjectives')  return pos === 'adjective';
  if (categoryFilter === 'adverbs')     return pos === 'adverb';
  if (categoryFilter === 'expressions') return pos === 'expression';
  return true;
}

// ============================================================
// Scoring & sorting
// ============================================================

function uniqueById(items: any[]): any[] {
  const seen   = new Set<string>();
  const result: any[] = [];
  for (const item of items) {
    if (!item?.id || seen.has(item.id)) continue;
    seen.add(item.id);
    result.push(item);
  }
  return result;
}

function scoreLearningCandidate(item: any) {
  const srs       = item?.srs || {};
  const frequency = typeof item?.frequency === 'number' ? item.frequency : 999999;
  const freqBoost = frequency > 0 ? Math.max(0, 60 - Math.log10(frequency + 1) * 12) : 0;

  let statusBoost = 0;
  if (srs.memory_status === 'weak')          statusBoost = 45;
  if (srs.memory_status === 'active')        statusBoost = 20;
  if (srs.memory_status === 'reinforcement') statusBoost = 8;
  if (srs.memory_status === 'passive_known') statusBoost = -80;

  return (
    (srs.priority_score || 0) +
    (srs.weak_score     || 0) * 1.3 +
    (srs.queue_score    || 0) * 0.8 +
    Math.min(srs.personal_hits || 0, 30) * 4 +
    freqBoost +
    statusBoost
  );
}

function sortByLearningPriority<T>(items: T[]) {
  return [...items].sort((a: any, b: any) =>
    scoreLearningCandidate(b) - scoreLearningCandidate(a)
  );
}

// ============================================================
// SRS calculations
// ============================================================

function clampNumber(value: number, min: number, max: number) {
  if (Number.isNaN(value)) return min;
  return Math.min(max, Math.max(min, value));
}

function addHours(date: Date, hours: number) {
  const next = new Date(date);
  next.setHours(next.getHours() + hours);
  return next;
}

function addDays(date: Date, days: number) {
  const next = new Date(date);
  next.setDate(next.getDate() + days);
  return next;
}

function calculateAdaptiveIntervalDays(params: {
  difficulty:            'hard' | 'medium' | 'easy';
  previousInterval:      number;
  previousStability:     number;
  previousDifficulty:    number;
  previousWeakScore:     number;
  previousMemoryScore:   number;
  previousPersonalHits:  number;
  previousMemoryStatus?: string | null;
}): number {
  const weakPenalty =
    params.previousWeakScore >= 80 ? 0.35 :
    params.previousWeakScore >= 50 ? 0.55 :
    params.previousWeakScore >= 20 ? 0.75 : 1;

  const memoryBonus =
    params.previousMemoryScore >= 85 ? 1.35 :
    params.previousMemoryScore >= 60 ? 1.15 :
    params.previousMemoryScore >= 35 ? 1    : 0.85;

  const readingBonus =
    params.previousPersonalHits >= 10 ? 1.18 :
    params.previousPersonalHits >= 3  ? 1.08 : 1;

  if (params.difficulty === 'hard') return 0;

  if (params.difficulty === 'medium') {
    const base = params.previousInterval <= 0
      ? 1
      : Math.max(1, Math.round(params.previousInterval * 1.45));
    return clampNumber(
      Math.round(base * weakPenalty * memoryBonus * readingBonus), 1, 30
    );
  }

  const base = params.previousInterval <= 0
    ? 3
    : Math.max(3, Math.round(params.previousInterval * 2.35));
  const passiveBonus = params.previousMemoryStatus === 'passive_known' ? 1.4 : 1;
  return clampNumber(
    Math.round(base * weakPenalty * memoryBonus * readingBonus * passiveBonus), 3, 120
  );
}

function calculateAdaptiveNextDueAt(params: {
  difficulty:   'hard' | 'medium' | 'easy';
  intervalDays: number;
  weakScore:    number;
  memoryStatus: string;
}): string {
  const now = new Date();
  if (params.difficulty === 'hard') {
    if (params.weakScore >= 80) return addHours(now, 2).toISOString();
    if (params.weakScore >= 50) return addHours(now, 4).toISOString();
    return addHours(now, 6).toISOString();
  }
  if (params.intervalDays <= 0) return addHours(now, 6).toISOString();
  if (params.memoryStatus === 'weak') {
    return addDays(now, Math.min(params.intervalDays, 2)).toISOString();
  }
  if (params.memoryStatus === 'passive_known') {
    return addDays(now, Math.max(params.intervalDays, 45)).toISOString();
  }
  return addDays(now, params.intervalDays).toISOString();
}

function calculateMemoryStatus(params: {
  difficulty:   'hard' | 'medium' | 'easy';
  repetitions:  number;
  lapses:       number;
  intervalDays: number;
  weakScore:    number;
  memoryScore:  number;
}): string {
  if (params.difficulty === 'hard' || params.weakScore >= 70 || params.lapses >= 3) return 'weak';
  if (
    params.repetitions >= 12 && params.lapses === 0 &&
    params.intervalDays >= 45 && params.memoryScore >= 85
  ) return 'passive_known';
  if (params.repetitions >= 4 && params.intervalDays >= 7 && params.memoryScore >= 45) {
    return 'reinforcement';
  }
  return 'active';
}

function calculateMemoryScores(params: {
  difficulty:   'hard' | 'medium' | 'easy';
  previous?:    SrsPrevious | null;
  repetitions:  number;
  lapses:       number;
  intervalDays: number;
  queueScore:   number;
}) {
  const previous          = params.previous;
  const prevMemoryScore   = previous?.memory_score      ?? 0;
  const prevWeakScore     = previous?.weak_score        ?? 0;
  const prevRecognition   = previous?.recognition_score ?? 0;
  const prevProduction    = previous?.production_score  ?? 0;
  const prevPersonalHits  = previous?.personal_hits     ?? 0;

  let memoryDelta = 0, weakDelta = 0, recognitionDelta = 0, productionDelta = 0;

  if (params.difficulty === 'easy') {
    memoryDelta = 12; weakDelta = -10; recognitionDelta = 8;  productionDelta = 8;
  } else if (params.difficulty === 'medium') {
    memoryDelta = 5;  weakDelta = -3;  recognitionDelta = 4;  productionDelta = 3;
  } else {
    memoryDelta = -18; weakDelta = 25; recognitionDelta = -8; productionDelta = -10;
  }

  const memoryScore = clampNumber(
    prevMemoryScore + memoryDelta + Math.min(params.intervalDays, 30) * 0.4, 0, 100
  );
  const weakScore = clampNumber(
    prevWeakScore + weakDelta + params.lapses * 4, 0, 100
  );
  const recognitionScore = clampNumber(prevRecognition + recognitionDelta, 0, 100);
  const productionScore  = clampNumber(prevProduction  + productionDelta,  0, 100);
  const priorityScore    = Math.round(
    params.queueScore +
    weakScore * 1.4 +
    Math.max(0, 100 - memoryScore) * 0.5 +
    Math.min(prevPersonalHits, 20) * 4
  );

  const memoryStatus = calculateMemoryStatus({
    difficulty:   params.difficulty,
    repetitions:  params.repetitions,
    lapses:       params.lapses,
    intervalDays: params.intervalDays,
    weakScore,
    memoryScore,
  });

  return {
    memory_status:        memoryStatus,
    memory_score:         Math.round(memoryScore),
    priority_score:       Math.round(priorityScore),
    weak_score:           Math.round(weakScore),
    recognition_score:    Math.round(recognitionScore),
    production_score:     Math.round(productionScore),
    review_interval_days: params.intervalDays,
  };
}

function calculateSrsUpdate(params: {
  difficulty: 'hard' | 'medium' | 'easy';
  previous?:  SrsPrevious | null;
}) {
  const previous = params.previous;

  const previousInterval     = previous?.review_interval_days ?? previous?.interval_days ?? 0;
  const previousRepetitions  = previous?.repetitions    || 0;
  const previousLapses       = previous?.lapses         || 0;
  const previousStability    = previous?.stability      || 1;
  const previousDifficulty   = previous?.difficulty_val || 5;
  const previousWeakScore    = previous?.weak_score     || 0;
  const previousMemoryScore  = previous?.memory_score   || 0;
  const previousPersonalHits = previous?.personal_hits  || 0;
  const previousMemoryStatus = previous?.memory_status  || 'active';

  let stability       = previousStability;
  let difficultyValue = previousDifficulty;
  let lapses          = previousLapses;
  let queueScore      = 0;

  const intervalDays = calculateAdaptiveIntervalDays({
    difficulty:           params.difficulty,
    previousInterval,
    previousStability,
    previousDifficulty,
    previousWeakScore,
    previousMemoryScore,
    previousPersonalHits,
    previousMemoryStatus,
  });

  if (params.difficulty === 'easy') {
    stability       = clampNumber(stability + 1.35 + previousMemoryScore / 100, 0.5, 20);
    difficultyValue = clampNumber(difficultyValue - 0.45, 1, 10);
    queueScore      = Math.max(0,
      difficultyValue * 3.5 + lapses * 8 +
      previousWeakScore * 0.35 - previousMemoryScore * 0.25
    );
  } else if (params.difficulty === 'medium') {
    stability       = clampNumber(stability + 0.55, 0.5, 20);
    difficultyValue = clampNumber(difficultyValue + 0.05, 1, 10);
    queueScore      = Math.max(20,
      difficultyValue * 5 + lapses * 10 +
      previousWeakScore * 0.55 - previousMemoryScore * 0.15
    );
  } else {
    stability       = Math.max(0.5, stability - 0.8);
    difficultyValue = Math.min(10, difficultyValue + 0.9);
    lapses         += 1;
    queueScore      = Math.max(90, 100 + previousWeakScore * 0.45);
  }

  const repetitions = previousRepetitions + 1;
  const memory      = calculateMemoryScores({
    difficulty:   params.difficulty,
    previous,
    repetitions,
    lapses,
    intervalDays,
    queueScore,
  });

  const nextDueAt = calculateAdaptiveNextDueAt({
    difficulty:   params.difficulty,
    intervalDays,
    weakScore:    memory.weak_score,
    memoryStatus: memory.memory_status,
  });

  return {
    interval_days:    intervalDays,
    repetitions,
    lapses,
    stability,
    difficulty_val:   difficultyValue,
    retention:
      params.difficulty === 'easy'   ? 0.93 :
      params.difficulty === 'medium' ? 0.88 : 0.72,
    queue_score:      Math.round(queueScore),
    last_reviewed_at: new Date().toISOString(),
    next_due_at:      nextDueAt,
    ...memory,
  };
}

// ============================================================
// Learning progress helpers
// ============================================================

async function getLearningProgressIds(userId: string): Promise<string[]> {
  const { data: { session } } = await supabase.auth.getSession();
  console.log('=== AUTH DEBUG ===');
  console.log('userId:', userId);
  console.log('session uid:', session?.user?.id ?? 'NO SESSION');
  console.log('has token:', !!session?.access_token);

  const { data, error } = await supabase
    .from('learning_progress')
    .select('lexeme_id')
    .eq('user_id', userId);

  if (error) throw new Error(error.message);
  return (data || []).map((item: any) => item.lexeme_id).filter(Boolean);
}

async function getPreviousSrs(userId: string, lexemeId: string): Promise<SrsPrevious | null> {
  const { data, error } = await supabase
    .from('learning_progress')
    .select('*')
    .eq('user_id', userId)
    .eq('lexeme_id', lexemeId)
    .maybeSingle();

  if (error) throw new Error(error.message);
  return data || null;
}

// ============================================================
// Fetch word sets
// ============================================================

async function fetchNewWords(params: {
  userId:         string;
  categoryFilter: string;
  limit:          number;
  includeReference?: boolean;
  raw?: boolean;
}) {
  const reviewedIds = await getLearningProgressIds(params.userId);

  let query = supabase
    .from('lexemes')
    .select(LEXEME_SELECT)
    .eq('status', 'New')
    .or(trainingAdmissionFilter(params.includeReference));

  query = applyCategoryFilterToQuery(query, params.categoryFilter);

  if (reviewedIds.length > 0) {
    query = query.not('id', 'in', `(${reviewedIds.join(',')})`);
  }

  query = query.limit(params.limit);

  const { data, error } = await query;
  if (error) throw new Error(error.message);
  return params.raw ? (data || []) : await mapLexemeRows(data || []);
}

async function fetchDueWords(params: {
  userId:         string;
  categoryFilter: string;
  limit:          number;
  includeReference?: boolean;
  raw?: boolean;
}) {
  const now = new Date().toISOString();

  const { data, error } = await supabase
    .from('learning_progress')
    .select(`
      next_due_at, priority_score, weak_score, memory_status,
      lexemes (${LEXEME_SELECT})
    `)
    .eq('user_id', params.userId)
    .or(trainingAdmissionFilter(params.includeReference), { referencedTable: 'lexemes' })
    .lte('next_due_at', now)
    .order('next_due_at', { ascending: true })
    .limit(params.limit * 3);

  if (error) throw new Error(error.message);

  const mapped2 = (params.raw ? attachSrsMetaToLexemeRows(data || [], params.includeReference) : await mapLexemeRows(attachSrsMetaToLexemeRows(data || [], params.includeReference)));
  return sortByLearningPriority(
    mapped2.filter((item) => matchesCategoryFilter(item, params.categoryFilter))
  ).slice(0, params.limit);
}

async function fetchWeakWords(params: {
  userId:         string;
  categoryFilter: string;
  limit:          number;
  includeReference?: boolean;
  raw?: boolean;
}) {
  const { data, error } = await supabase
    .from('learning_progress')
    .select(`
      queue_score, priority_score, weak_score, memory_status,
      difficulty_val, lapses, repetitions,
      lexemes (${LEXEME_SELECT})
    `)
    .eq('user_id', params.userId)
    .or(trainingAdmissionFilter(params.includeReference), { referencedTable: 'lexemes' })
    .or('weak_score.gte.20,priority_score.gte.75,queue_score.gte.60,lapses.gte.1,difficulty_val.gte.7')
    .order('priority_score', { ascending: false, nullsFirst: false })
    .limit(params.limit * 3);

  if (error) throw new Error(error.message);

  const mapped3 = (params.raw ? attachSrsMetaToLexemeRows(data || [], params.includeReference) : await mapLexemeRows(attachSrsMetaToLexemeRows(data || [], params.includeReference)));
  return sortByLearningPriority(
    mapped3.filter((item) => matchesCategoryFilter(item, params.categoryFilter))
  ).slice(0, params.limit);
}

async function fetchPriorityWords(params: {
  userId:         string;
  categoryFilter: string;
  limit:          number;
  includeReference?: boolean;
  raw?: boolean;
}) {
  const { data, error } = await supabase
    .from('learning_progress')
    .select(`
      priority_score, weak_score, queue_score, memory_status,
      memory_score, personal_hits, repetitions, lapses,
      difficulty_val, last_seen_in_reading, next_due_at,
      lexemes (${LEXEME_SELECT})
    `)
    .eq('user_id', params.userId)
    .or(trainingAdmissionFilter(params.includeReference), { referencedTable: 'lexemes' })
    .or('personal_hits.gte.1,priority_score.gte.30,weak_score.gte.20')
    .order('priority_score', { ascending: false, nullsFirst: false })
    .limit(params.limit * 4);

  if (error) throw new Error(error.message);

  const mapped4 = (params.raw ? attachSrsMetaToLexemeRows(data || [], params.includeReference) : await mapLexemeRows(attachSrsMetaToLexemeRows(data || [], params.includeReference)));
  return sortByLearningPriority(
    mapped4
      .filter((item) => matchesCategoryFilter(item, params.categoryFilter))
      .filter((item: any) => item?.srs?.memory_status !== 'passive_known')
  ).slice(0, params.limit);
}

async function fetchAllLearningWords(params: {
  userId:         string;
  categoryFilter: string;
  limit:          number;
  includeReference?: boolean;
}) {
  const dueLimit      = Math.ceil(params.limit * 0.4);
  const weakLimit     = Math.ceil(params.limit * 0.3);
  const priorityLimit = Math.ceil(params.limit * 0.25);
  const newLimit      = params.limit;

  const [dueWords, weakWords, priorityWords, newWords] = await Promise.all([
    fetchDueWords     ({ ...params, limit: dueLimit, raw: true }),
    fetchWeakWords    ({ ...params, limit: weakLimit, raw: true }),
    fetchPriorityWords({ ...params, limit: priorityLimit, raw: true }),
    fetchNewWords     ({ ...params, limit: newLimit, raw: true }),
  ]);

  return mapLexemeRows(uniqueById([
    ...dueWords, ...weakWords, ...priorityWords, ...newWords,
  ]).slice(0, params.limit));
}

// ============================================================
// Public: getLearningWordsFromSupabase
// ============================================================

// D10 25.10.2026 (agreed, point 4 "B"): a card without a translation (no
// Lexin, no AI) is not trained until a translation appears. It stays in the
// database, in search and in the reading-mode list of problem words.
function hasTranslation(item: any): boolean {
  return Boolean(String(item?.ua ?? '').trim() || String(item?.en ?? '').trim());
}

// C-1216-13: nor a card whose old translation the review did not confirm (it stays in search and in the problem words)
function isTrainable(item: any): boolean {
  return hasTranslation(item) && item?.translation_unconfirmed !== true;
}

const pendingLearningLoads = new Map<string, Promise<any[]>>();
export function getLearningWordsFromSupabase(settings?: LearningSettings): Promise<any[]> {
  const limit = settings?.daily_limit || 50;
  const includeReference = settings?.train_reference_words ?? useSettingsStore.getState().train_reference_words;
  const key = JSON.stringify([settings?.preferred_user || getCurrentUserId(),settings?.category_filter || 'all',settings?.study_set || 'all',limit,includeReference]);
  const pending = pendingLearningLoads.get(key);
  if (pending) return pending;
  const started = Date.now();
  const request = (async()=>{
    const words = await getLearningWordsUnfiltered({ ...(settings ?? {}), daily_limit: limit * 2, train_reference_words: includeReference } as LearningSettings);
    const result = (words as any[]).filter(isTrainable).slice(0,limit);
    console.info('[training-load]',{elapsed_ms:Date.now()-started,cards:result.length});
    return result;
  })();
  pendingLearningLoads.set(key,request);
  const clear = ()=>{if(pendingLearningLoads.get(key)===request)pendingLearningLoads.delete(key);};
  void request.then(clear,clear);
  return request;
}

async function getLearningWordsUnfiltered(settings?: LearningSettings) {
  const userId         = settings?.preferred_user  || getCurrentUserId();
  const categoryFilter = settings?.category_filter || 'all';
  const limit          = settings?.daily_limit      || 50;

  const includeReference = settings?.train_reference_words === true;

  const studySet: StudySet =
    settings?.study_set === 'new'  ? 'new'  :
    settings?.study_set === 'weak' ? 'weak' :
    settings?.study_set === 'due'  ? 'due'  : 'all';

  if (studySet === 'new')  return fetchNewWords ({ userId, categoryFilter, limit, includeReference });
  if (studySet === 'weak') return fetchWeakWords({ userId, categoryFilter, limit, includeReference });
  if (studySet === 'due')  return fetchDueWords ({ userId, categoryFilter, limit, includeReference });

  return fetchAllLearningWords({ userId, categoryFilter, limit, includeReference });
}

// ============================================================
// Public: saveReviewToSupabase
// ============================================================

export async function saveReviewToSupabase(payload: {
  user:       string;
  mode:       string;
  word:       string;
  answer?:    string;
  correct:    boolean;
  difficulty: 'hard' | 'medium' | 'easy';
  lexemeId?:  string;
  wordId?:    string;
}) {
  const userId   = payload.user || getCurrentUserId();
  const lexemeId = (await resolveLookupCardIds(supabase,[payload.lexemeId || payload.wordId || '']))[0];
  if (!lexemeId) throw new Error('Missing lexemeId');

  const { error: reviewError } = await supabase.from('reviews').insert({
    user_id:     userId,
    lexeme_id:   lexemeId,
    mode:        payload.mode,
    answer:      payload.answer || '',
    correct:     payload.correct,
    difficulty:  payload.difficulty,
    reviewed_at: new Date().toISOString(),
  });

  if (reviewError) throw new Error(reviewError.message);

  const previousSrs = await getPreviousSrs(userId, lexemeId);
  const srsUpdate   = calculateSrsUpdate({
    difficulty: payload.difficulty,
    previous:   previousSrs,
  });

  const { error: srsError } = await supabase
    .from('learning_progress')
    .upsert({
      user_id:    userId,
      lexeme_id:  lexemeId,
      ...srsUpdate,
      updated_at: new Date().toISOString(),
    }, { onConflict: 'user_id,lexeme_id' });

  if (srsError) throw new Error(srsError.message);

  return { ok: true, srs: srsUpdate };
}

// ============================================================
// Public: getDashboardStatsFromSupabase
// ============================================================

export async function getDashboardStatsFromSupabase(preferredUser?: string) {
  const userId = preferredUser || getCurrentUserId();

  const today = new Date();
  today.setHours(0, 0, 0, 0);
  const todayIso = today.toISOString();
  const nowIso   = new Date().toISOString();

  const [
    totalResult,
    learnedResult,
    weakResult,
    dueResult,
    reviewsTodayResult,
    accuracyTodayResult,
  ] = await Promise.all([
    supabase.from('lexemes').select('id', { count: 'exact', head: true }).eq('is_learning_lexeme', true),

    supabase.from('learning_progress')
      .select('id', { count: 'exact', head: true })
      .eq('user_id', userId),

    supabase.from('learning_progress')
      .select('id', { count: 'exact', head: true })
      .eq('user_id', userId)
      .or('weak_score.gte.20,priority_score.gte.75,queue_score.gte.60,lapses.gte.1,difficulty_val.gte.7'),

    supabase.from('learning_progress')
      .select('id', { count: 'exact', head: true })
      .eq('user_id', userId)
      .lte('next_due_at', nowIso),

    supabase.from('reviews')
      .select('id', { count: 'exact', head: true })
      .eq('user_id', userId)
      .gte('reviewed_at', todayIso),

    supabase.from('reviews')
      .select('correct')
      .eq('user_id', userId)
      .gte('reviewed_at', todayIso),
  ]);

  const reviewsToday = reviewsTodayResult.count || 0;
  const accuracyRows = accuracyTodayResult.data  || [];
  const correctCount = accuracyRows.filter((item: any) => item.correct).length;
  const accuracy     = reviewsToday > 0
    ? Math.round((correctCount / reviewsToday) * 100) : 0;

  return {
    totalWords:    totalResult.count    || 0,
    learnedWords:  learnedResult.count  || 0,
    weakWords:     weakResult.count     || 0,
    dueToday:      dueResult.count      || 0,
    reviewsToday,
    accuracyToday: accuracy,
  };
}

// ============================================================
// Public: getFunctionWordKeysFromSupabase
// ============================================================

// D10 plan F4 (rule R11): function words (jeg, det, i, og ...) are recognised
// by text analysis but never offered for learning. They are excluded from
// getReadingLexemesFromSupabase (is_learning_lexeme = true), so without this
// list the word map showed them as "not in database" candidates.
// Returns normalized keys: lemmas / display forms of lexemes marked as function
// words, plus the function_word admission rule values when the app may read
// them (best effort; an error there is ignored).
export async function getFunctionWordKeysFromSupabase(): Promise<Set<string>> {
  const keys = new Set<string>();
  const add = (value: unknown) => {
    const v = String(value ?? '').trim().toLowerCase();
    if (v) keys.add(v);
  };
  const { data, error } = await supabase
    .from('lexemes')
    .select('lemma, display_form, dictionary_exclusion_reason')
    // C-1117-01: function-word cards are 'active' now (fully processed), only not for learning
    .eq('is_learning_lexeme', false)
    .like('dictionary_exclusion_reason', 'function_word_%')
    .limit(1000);
  if (error) throw new Error(error.message);
  for (const row of data || []) {
    add((row as any).lemma);
    add((row as any).display_form);
  }
  try {
    const { data: rules } = await supabase
      .from('dictionary_admission_rules')
      .select('normalized_value')
      .eq('rule_type', 'function_word')
      .eq('is_active', true)
      .is('pos', null)
      .limit(1000);
    for (const row of rules || []) add((row as any).normalized_value);
  } catch {
    // rules table not readable for the app: lexemes above are enough
  }
  return keys;
}

// ============================================================
// Public: getReadingLexemesFromSupabase
// ============================================================

export async function getReadingLexemesFromSupabase(preferredUser?: string) {
  const userId    = preferredUser || getCurrentUserId();
  const PAGE_SIZE = 1000;
  let allLexemes: any[] = [];
  let from     = 0;
  let hasMore  = true;

  while (hasMore) {
    const { data, error } = await supabase
      .from('lexemes')
      .select(LEXEME_SELECT)
      .or(trainingAdmissionFilter(useSettingsStore.getState().train_reference_words))
      .range(from, from + PAGE_SIZE - 1)
      .limit(PAGE_SIZE);

    if (error) throw new Error(error.message);
    const rows = data || [];
    allLexemes = [...allLexemes, ...rows];
    hasMore    = rows.length === PAGE_SIZE;
    from      += PAGE_SIZE;
  }

  const { data: learnedData, error: learnedError } = await supabase
    .from('learning_progress')
    .select('lexeme_id')
    .eq('user_id', userId);

  if (learnedError) throw new Error(learnedError.message);

  const learnedIds = new Set(
    (learnedData || []).map((item: any) => item.lexeme_id).filter(Boolean)
  );

  const mappedAll = await mapLexemeRows(allLexemes);
  return mappedAll.map((word: any) => ({
    ...word,
    learned: learnedIds.has(word.id),
  }));
}

// Hydrate exact resolver/360 IDs through the same forms, translations and
// examples read model used by the reading list. Never resolve by lemma here.
export async function getLexemesByIdsFromSupabase(ids: string[]): Promise<any[]> {
  const unique = await resolveLookupCardIds(supabase,ids);
  if (!unique.length) return [];
  const rows: any[] = [];
  for (let start = 0; start < unique.length; start += 100) {
    const { data, error } = await supabase.from('lexemes')
      .select(LEXEME_SELECT).in('id', unique.slice(start, start + 100))
      .or('dictionary_status.is.null,dictionary_status.eq.active');
    if (error) throw new Error(error.message);
    rows.push(...(data || []));
  }
  return mapLexemeRows(rows);
}

// ============================================================
// Public: addLexemeToLearningFromSupabase
// ============================================================

export async function addLexemeToLearningFromSupabase(params: {
  preferred_user?: string;
  lexemeId:        string;
}) {
  const userId   = params.preferred_user || getCurrentUserId();
  const lexemeId = (await resolveLookupCardIds(supabase,[params.lexemeId]))[0];
  if (!lexemeId) throw new Error('Missing lexemeId');

  const { data: lexemeRow, error: lexemeError } = await supabase
    .from('lexemes')
    .select('id, pos, is_learning_lexeme, dictionary_status, dictionary_exclusion_reason')
    .eq('id', lexemeId)
    .maybeSingle();

  if (lexemeError) throw new Error(lexemeError.message);
  if (!lexemeRow) throw new Error('Lexeme not found');
  if (!canTrainCard(lexemeRow, useSettingsStore.getState().train_reference_words)) {
    throw new Error(`This lexeme is excluded from learning: ${lexemeRow.dictionary_exclusion_reason || lexemeRow.dictionary_status || 'not_learning_lexeme'}`);
  }

  const { data: existing } = await supabase
    .from('learning_progress')
    .select('id')
    .eq('user_id', userId)
    .eq('lexeme_id', lexemeId)
    .maybeSingle();

  if (existing?.id) return { ok: true, alreadyExists: true };

  const now = new Date().toISOString();

  const { error } = await supabase.from('learning_progress').insert({
    user_id:        userId,
    lexeme_id:      lexemeId,
    status:         'New',
    ease_factor:    2.5,
    interval_days:  0,
    repetitions:    0,
    lapses:         0,
    stability:      1,
    difficulty_val: 5,
    retention:      0.9,
    queue_score:    20,
    memory_status:  'active',
    memory_score:   0,
    priority_score: 35,
    weak_score:     0,
    next_due_at:    now,
    updated_at:     now,
  });

  if (error) throw new Error(error.message);
  return { ok: true, alreadyExists: false };
}

// ============================================================
// Public: boostReadingLexemeHitsInSupabase
// ============================================================

export async function boostReadingLexemeHitsInSupabase(params: {
  preferred_user?: string;
  lexemeIds:       string[];
}) {
  const userId    = params.preferred_user || getCurrentUserId();
  const uniqueIds = Array.from(new Set((params.lexemeIds || []).filter(Boolean)));
  if (!uniqueIds.length) return { ok: true, updated: 0 };

  const now = new Date().toISOString();

  const { data: existingRows } = await supabase
    .from('learning_progress')
    .select('lexeme_id, personal_hits, priority_score')
    .eq('user_id', userId)
    .in('lexeme_id', uniqueIds);

  const existingMap = new Map(
    (existingRows || []).map((item: any) => [item.lexeme_id, item])
  );

  // Reading a text never puts a word into the user's learning: only words
  // already in learning get their reading hits counted. Words enter learning
  // by the user's choice (card "add to learning", reading-mode save).
  const rowsToUpsert = uniqueIds.filter((lexemeId) => existingMap.has(lexemeId)).map((lexemeId) => {
    const existing         = existingMap.get(lexemeId);
    const nextPersonalHits = (existing?.personal_hits || 0) + 1;
    const currentPriority  = existing?.priority_score || 0;

    // Only the reading counters are written. Repetition progress (status,
    // repetitions, interval, ease, ...) is left as training made it; it was
    // previously reset to "New" every time the word was read.
    return {
      user_id:              userId,
      lexeme_id:            lexemeId,
      personal_hits:        nextPersonalHits,
      priority_score:       Math.min(150, currentPriority + 5),
      last_seen_in_reading: now,
      updated_at:           now,
    };
  });

  if (!rowsToUpsert.length) return { ok: true, updated: 0 };

  // UPDATE of existing rows only (an upsert would try to insert a partial row).
  for (let start = 0; start < rowsToUpsert.length; start += 10) {
    const results = await Promise.all(rowsToUpsert.slice(start, start + 10).map(({ user_id, lexeme_id, ...fields }) =>
      supabase
        .from('learning_progress')
        .update(fields)
        .eq('user_id', user_id)
        .eq('lexeme_id', lexeme_id)
    ));
    const failed = results.find((result) => result.error);
    if (failed?.error) throw new Error(failed.error.message);
  }
  return { ok: true, updated: rowsToUpsert.length };
}

// ============================================================
// Public: searchLexemeInSupabase
// ============================================================

export async function searchLexemeInSupabase(query: string): Promise<any> {
  const keys = lexemeLookupKeys(query,normalizeLexemeSearchKey);
  if (!keys.length) return { found: false, item: null, items: [] };
  const expressionKey=normalizeLexemeSearchKey(String(query??'').trim().replace(/^å\s+/i,''));
  const canonical=await canonicalExpressionLookup(supabase,expressionKey,LEXEME_SELECT);
  if(canonical){
    const items=await mapLexemeRows([canonical]);
    return {found:items.length>0,item:items[0]??null,items};
  }

  for (const key of keys) {
    const { data, error } = await supabase
      .from('lexemes')
      .select(LEXEME_SELECT)
      .eq('is_learning_lexeme', true)
      .or(`lemma.eq.${key},display_form.eq.${key}`)
      .order('pos', { ascending: true })
      .order('id', { ascending: true });

    if (error) throw new Error(error.message);
    if (data?.length) {
      const items = await mapLexemeRows(data);
      return { found: true, item: items[0] ?? null, items };
    }
  }

  for (const key of keys) {
    const { data, error } = await supabase
      .from('lexemes')
      .select(LEXEME_SELECT)
      .eq('is_learning_lexeme', true)
      .or(`lemma.ilike.${key},display_form.ilike.${key}`)
      .order('pos', { ascending: true })
      .order('id', { ascending: true });

    if (error) throw new Error(error.message);
    if (data?.length) {
      const items = await mapLexemeRows(data);
      return { found: true, item: items[0] ?? null, items };
    }
  }

  // C-1201-17 (decided 02.12.2026): an expression card a fresh analysis did not confirm is out of training only; search
  // still shows it (grey, not trainable), so the user sees why it is not in the lists
  for (const key of keys) {
    const { data, error } = await supabase
      .from('lexemes')
      .select(LEXEME_SELECT)
      .eq('dictionary_exclusion_reason', UNCONFIRMED_EXPRESSION_REASON)
      .or(`lemma.ilike.${key},display_form.ilike.${key}`)
      .order('id', { ascending: true });

    if (error) throw new Error(error.message);
    if (data?.length) {
      const items = await mapLexemeRows(data);
      return { found: true, item: items[0] ?? null, items };
    }
  }

  return { found: false, item: null, items: [] };
}

// C-1201-17: exclusion reason of an expression card out of training (SQL 20261202210000)
export const UNCONFIRMED_EXPRESSION_REASON = 'c1201_17_expression_not_confirmed';

// ============================================================
// Public: searchLexemesByFormInSupabase
// D10 23.10.2026: a word form typed in "Check" (tok, er, brennen) -> the
// learning cards it is a form of. Same form tables as the text analysis:
// Ordbøkene forms (lexeme_form_display_v2, Bokmål), forms of a compound by
// its head and NAOB noun forms. The cards come through the same read model
// (mapLexemeRows), so list, preview and card show the same data.
// ============================================================

const FORM_TABLES: Array<{ table: string; bokmalOnly: boolean }> = [
  { table: 'lexeme_form_display_v2', bokmalOnly: true },
  { table: 'lexeme_compound_head_forms_v1', bokmalOnly: false },
  { table: 'lexeme_naob_forms_v1', bokmalOnly: false },
];

export async function searchLexemesByFormInSupabase(query: string): Promise<any[]> {
  const form = normalizeLexemeSearchKey(String(query || '').replace(/^å\s+/i, ''));
  if (!form || /[\s"{},]/.test(form)) return [];
  const formKeys = new Map<string, string[]>();
  // D10 24.10.2026 (v2): one query per column with .contains() instead of an
  // .or() string: the quoted array literal inside .or() was not matched.
  for (const { table, bokmalOnly } of FORM_TABLES) {
    for (const column of ['primary_values', 'alternative_values']) {
      let q = supabase.from(table).select('lexeme_id, form_key').contains(column, [form]).limit(50);
      if (bokmalOnly) q = q.eq('dictionary_code', 'bm');
      const { data, error } = await q;
      if (error) {
        // an addition: a table that cannot be read gives no form matches
        console.warn(`[search] form lookup in ${table}.${column} failed`, error.message);
        continue;
      }
      for (const row of (data ?? []) as any[]) {
        const id = String(row?.lexeme_id ?? '');
        if (!id) continue;
        formKeys.set(id, [...new Set([...(formKeys.get(id) ?? []), String(row?.form_key ?? '')])].filter(Boolean));
      }
    }
  }
  const ids = [...formKeys.keys()];
  if (!ids.length) return [];
  const rows: any[] = [];
  for (let start = 0; start < ids.length; start += 100) {
    const { data, error } = await supabase.from('lexemes')
      .select(LEXEME_SELECT)
      .in('id', ids.slice(start, start + 100))
      .eq('is_learning_lexeme', true);
    if (error) throw new Error(error.message);
    rows.push(...(data ?? []));
  }
  const items = await mapLexemeRows(rows);
  return items.map((item: any) => ({ ...item, matchedForm: form, matchedFormKeys: formKeys.get(String(item.id)) ?? [] }));
}

// ============================================================
// Public: addExpressionCandidateToSupabase
// ============================================================

export async function addExpressionCandidateToSupabase(params: {
  candidate:       any;
  preferred_user?: string;
}): Promise<any> {
  const candidate   = params.candidate || {};
  const lemma       = expressionLemmaFromCandidate(candidate);
  const displayForm = String(candidate.display_form || candidate.text || lemma).trim() || lemma;

  if (!lemma) return { ok: false, message: 'Missing expression lemma' };

  const existing = await searchLexemeInSupabase(lemma);
  if (existing?.found && existing?.item) {
    return { ok: true, alreadyExists: true, item: existing.item };
  }

  const payload = {
    lemma,
    pos:              'expression',
    display_form:     displayForm,
    example:          candidate.example      || null,
    notes:            candidate.notes_ua     || candidate.notes          || null,
    cefr:             candidate.cefr         || null,
    frequency_rank:   candidate.frequency_rank  ?? null,
    frequency_level:  candidateFrequencyLevel(candidate) || null,
    frequency_source: candidate.frequency_source || (candidate.frequency_level ? 'gemini_estimate' : null),
    frequency_note:   candidate.frequency_note  || null,
    status:           'New',
    dictionary_status: 'active',
    is_learning_lexeme: true,
    source:           candidate.source || 'AI analyzer',
    verification:        candidate.verification === 'known_dictionary' ? 'verified_dictionary' : 'ai_candidate',
    verification_tier:   candidate.verification_tier   || 'ai_candidate',
    verification_status: candidate.verification_status || 'ai_candidate',
    source_verified:     candidate.source_verified     || null,
    enrichment_status: 'ai_candidate',
    enrichment_error:  null,
  };

  const { data, error } = await supabase
    .from('lexemes')
    // D10 D1-1: conflict target includes homograph_key (empty for normal cards).
    .upsert(payload, { onConflict: 'lemma,pos,homograph_key' })
    .select(LEXEME_SELECT)
    .single();

  if (error) return { ok: false, message: error.message };

  const subtype = candidate.expression_subtype || candidate.subtype || '';
  if (subtype && data?.id) {
    const { error: expressionError } = await supabase
      .from('expression_data')
      .upsert({ lexeme_id: data.id, expression_subtype: subtype }, { onConflict: 'lexeme_id' });

    if (expressionError) {
      console.warn('expression_data upsert error:', expressionError.message);
    }
  }

  const [mappedItem] = await mapLexemeRows([data]);

  return {
    ok:            true,
    alreadyExists: false,
    item: {
      ...mappedItem,
      expression_subtype: subtype || mappedItem?.expression_subtype || '',
    },
  };
}

// ============================================================
// Public: addLexemeToGlobalBaseFromSupabase
// — enrich-word removed; only works for words already in lexemes
// ============================================================

export async function addLexemeToGlobalBaseFromSupabase(params: {
  preferred_user?: string;
  word:            string;
  category?:       string;
  ua?:             string;
  en?:             string;
}): Promise<any> {
  const userId = params.preferred_user || getCurrentUserId();
  const found  = await searchLexemeInSupabase(params.word);

  if (found?.item) {
    await addLexemeToLearningFromSupabase({ preferred_user: userId, lexemeId: found.item.id });
    return { ok: true, alreadyExists: true, word: { ...found.item, learned: true } };
  }

  // enrich-word edge function was deleted — new words can no longer be
  // created automatically from here. The backend B-pipeline
  // (ordbokene-lexeme-pipeline-worker, naob-pipeline-worker) enriches
  // words asynchronously after analyze-text runs. Words will appear in
  // the base once that pipeline processes them.
  return {
    ok:      false,
    message: 'Word not found in database. It will be available after the enrichment pipeline processes it.',
  };
}

// ============================================================
// Public: translateSentenceWithAI
// — translate-sentence edge function was deleted; stub until replaced
// ============================================================

export async function translateSentenceWithAI(params: {
  sentence:        string;
  profileKey?:     string;
  targetLanguage?: 'ua' | 'en';
}): Promise<any> {
  // translate-sentence edge function was deleted as part of the legacy
  // cleanup (2026-06-22). A replacement implementation is needed —
  // either a new edge function or direct Gemini call from the client.
  throw new Error('Sentence translation is temporarily unavailable. The translate-sentence service has been removed and needs to be replaced.');
}

// ============================================================
// Public: analyzeTextViaGemini
// ============================================================

export type TextAnalysisMode = 'audit' | 'read';

// D10 25.10.2026 (agreed): "Failed to send a request to the Edge Function"
// = the request got no answer at all (network / gateway), nothing from our
// functions. It becomes an error with code NETWORK_UNAVAILABLE, and the
// screen shows a clear message in the app language.
//   networkAction 'preview': read only, retried once automatically;
//   networkAction 'send':    writes a job, NOT retried (the server may have
//                            received it; a retry could make a second job).
export const NETWORK_UNAVAILABLE = 'NETWORK_UNAVAILABLE';

function isNetworkFailure(error: any): boolean {
  return error?.name === 'FunctionsFetchError' ||
    /Failed to send a request to the Edge Function|Network request failed|Failed to fetch/i.test(String(error?.message ?? ''));
}

function networkError(action: 'preview' | 'send', cause: unknown): Error {
  const error: any = new Error(NETWORK_UNAVAILABLE);
  error.code = NETWORK_UNAVAILABLE;
  error.networkAction = action;
  error.cause = cause;
  return error;
}

// C-1206-04 (decided 06.12.2026, D74): one job per request. The same audit request (mode + word list + text) while it
// is running is answered by the running call (a double tap created two jobs: 13315e45 / 31294304); its request key is
// kept after a failure for 10 minutes, so pressing again after a lost answer gets the job the server already created
// (public.d10_create_analysis_job_v1 returns it) instead of a second one. A success forgets the key: a later analysis
// of the same text is a new job, as before.
const ANALYZE_IN_FLIGHT = new Map<string, Promise<any>>();
const ANALYZE_RETRY_KEYS = new Map<string, { key: string; at: number }>();
const ANALYZE_RETRY_KEY_MS = 10 * 60 * 1000;
function newAnalyzeRequestKey(): string {
  return `app_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 12)}${Math.random().toString(36).slice(2, 12)}`;
}

// audit: analyze-text writes every word of the text to the database (job).
// read:  analyze-text returns the same analysis without writing anything.
export async function analyzeTextViaGemini(
  textInput: string,
  options?: { analysisMode?: TextAnalysisMode; wordList?: boolean },
): Promise<any> {
  const body: Record<string, unknown> = { text: textInput };
  if (options?.analysisMode) body.analysis_mode = options.analysisMode;
  if (options?.wordList) body.mode = 'word_list';
  if ((options?.analysisMode ?? 'audit') !== 'audit') return invokeAnalyzeText(body);

  const signature = `${options?.wordList ? 'list' : 'text'}|${textInput}`;
  const running = ANALYZE_IN_FLIGHT.get(signature);
  if (running) return running;
  const kept = ANALYZE_RETRY_KEYS.get(signature);
  const key = kept && Date.now() - kept.at < ANALYZE_RETRY_KEY_MS ? kept.key : newAnalyzeRequestKey();
  body.request_key = key;
  const call = invokeAnalyzeText(body)
    .then((data) => { ANALYZE_RETRY_KEYS.delete(signature); return data; })
    .catch((error) => { ANALYZE_RETRY_KEYS.set(signature, { key, at: Date.now() }); throw error; })
    .finally(() => { ANALYZE_IN_FLIGHT.delete(signature); });
  ANALYZE_IN_FLIGHT.set(signature, call);
  return call;
}

async function invokeAnalyzeText(body: Record<string, unknown>): Promise<any> {
  const response = await supabase.functions.invoke('analyze-text', { body });

  if (response.error && isNetworkFailure(response.error)) throw networkError('send', response.error);
  if (response.error) throw new Error(response.error.message || 'analyze-text failed');
  if (!response.data?.ok) throw new Error(response.data?.message || 'analyze-text returned not ok');
  return response.data;
}

// Read mode: write only the words the user selected. They go through the
// normal audit pipeline as an isolated word list (no sentence context), so
// verification, enrichment and learning admission are the same as in audit.
export async function saveSelectedWordsToDatabase(words: string[]): Promise<any> {
  const unique = [...new Set(words.map((word) => String(word || '').trim()).filter(Boolean))];
  if (!unique.length) throw new Error('No words selected');
  return analyzeTextViaGemini(unique.join('\n'), { analysisMode: 'audit', wordList: true });
}

// ============================================================
// Apps Script — analyzeText через Gemini Edge Function
// ============================================================

export async function analyzeTextViaAppsScript(
  textInput: string,
  options?: { analysisMode?: TextAnalysisMode },
) {
  return analyzeTextViaGemini(textInput, options);
}

// ============================================================
// Deprecated stubs — обратная совместимость
// ============================================================

// D10 25.10.2026 (agreed): the input language is recognised by itself (no
// language switch): Cyrillic = Ukrainian; Latin = Norwegian first, English
// only when nothing Norwegian was found.
export function isCyrillicWord(query: string): boolean {
  return /[\u0400-\u04FF]/.test(String(query || ''));
}

// D10 24.11.2026 (C-1123-21, agreed): which Cyrillic language. Letters only Russian has (ы э ъ ё) -> 'ru'; letters
// only Ukrainian has (і ї є ґ) -> 'uk'; only common letters -> 'either' (Ukrainian first, as before; Russian only
// when the Ukrainian search found nothing).
export function cyrillicLanguage(query: string): 'uk' | 'ru' | 'either' {
  const q = String(query || '').toLocaleLowerCase('ru');
  if (/[ыэъё]/.test(q)) return 'ru';
  if (/[іїєґ]/.test(q)) return 'uk';
  return 'either';
}

// C-1123-21: a Russian word -> the Norwegian word(s) whose own Lexin bokmål-russisk translation is exactly it.
// Russian is used only for this step; the Norwegian words then go the usual way (database, then preview).
export async function norwegianLemmasFromRussian(query: string): Promise<string[]> {
  const word = String(query || '').trim();
  if (!word) return [];
  const { data, error } = await supabase.functions.invoke('read-word-preview', { body: { word, from: 'ru', lemmas_only: true } });
  if (error) {
    if (isNetworkFailure(error)) throw networkError('preview', error);
    throw new Error(error.message);
  }
  const lemmas = Array.isArray(data?.reverse?.lemmas) ? data.reverse.lemmas : [];
  return Array.from(new Set(lemmas.map((l: any) => String(l?.lemma ?? '').trim()).filter(Boolean))) as string[];
}

// Learning cards whose translation is exactly the Ukrainian / English word
// ("книга" -> bok). Each item carries matchedTranslation.
export async function searchLexemesByTranslationInSupabase(query: string, language: 'uk' | 'en'): Promise<any[]> {
  const text = String(query || '').trim();
  if (!text) return [];
  const { data, error } = await supabase.rpc('d10_lexemes_by_translation_v1', { p_text: text, p_language: language });
  if (error) throw new Error(error.message);
  const ids = ((data ?? []) as any[]).map((row) => String(row?.lexeme_id ?? '')).filter(Boolean);
  if (!ids.length) return [];
  const items = await getLexemesByIdsFromSupabase(ids);
  return items.map((item: any) => ({ ...item, matchedTranslation: text, matchedLanguage: language }));
}

function previewHasContent(preview: any): boolean {
  return Boolean(preview && ((Array.isArray(preview.variants) && preview.variants.length) ||
    String(preview.ua || '').trim() || String(preview.en || '').trim() ||
    preview.previewSource?.ordbokene === 'found'));
}

export async function inspectWordViaAppsScript(query: string) {
  // D10 25.10.2026: a Ukrainian word -> reverse preview only (it is never a
  // Norwegian lemma).
  // C-1123-21: a Russian word (or a common-letters word Ukrainian did not find) -> the same reverse preview through
  // Lexin bokmål-russisk; the cards of the Norwegian words are built as usual (Ordbøkene + Lexin bokmål-ukrainsk).
  if (isCyrillicWord(query)) {
    const language = cyrillicLanguage(query);
    try {
      if (language !== 'ru') {
        const preview = await previewWordFromSources(query, 'uk');
        if (previewHasContent(preview)) return { found: false, item: null, items: [], preview: { ...preview, matchedLanguage: 'uk' } };
        if (language === 'uk') return { found: false, item: null, items: [] };
      }
      const russian = await previewWordFromSources(query, 'ru');
      return previewHasContent(russian)
        ? { found: false, item: null, items: [], preview: { ...russian, matchedLanguage: 'ru' } }
        : { found: false, item: null, items: [] };
    } catch (error) {
      if ((error as any)?.code === NETWORK_UNAVAILABLE) throw error;
      console.warn('[reverse preview] unavailable', error);
      return { found: false, item: null, items: [] };
    }
  }
  // enrich-word was deleted — fall back to database search only.
  // Unknown words will no longer get an auto-generated preview;
  // the backend pipeline enriches them asynchronously.
  const found = await searchLexemeInSupabase(query);
  if (found?.found) return found;
  // (D10 25.10.2026: a network failure of the preview is passed on, so the
  // screen says "no connection" instead of "could not process the word")
  // D10 15.10.2026 (agreed): Read mode, word not in the database -> preview
  // from Ordbøkene + Lexin (read-word-preview), on tap only. Nothing is
  // written; saving goes through the usual job.
  try {
    const preview = await previewWordFromSources(query);
    if (!previewHasContent(preview)) {
      // D10 25.10.2026: nothing Norwegian -> the same word as English
      const english = await previewWordFromSources(query, 'en').catch(() => null);
      if (previewHasContent(english)) return { ...found, found: false, preview: { ...english, matchedLanguage: 'en' } };
    }
    return { ...found, found: false, preview };
  } catch (error) {
    if ((error as any)?.code === NETWORK_UNAVAILABLE) throw error;
    console.warn('[read preview] unavailable', error);
    return found;
  }
}

const PREVIEW_POS_LABEL: Record<string, string> = {
  noun: 'noun', verb: 'verb', adjective: 'adjective', adverb: 'adverb', determiner: 'determiner',
};

// Preview card of a word that is not in the database (shape of a word card:
// forms through the same read model as the database forms).
export async function previewWordFromSources(query: string, from?: 'uk' | 'en' | 'ru'): Promise<any> {
  // from: the word is Ukrainian / English (reverse search through Lexin)
  const body = from ? { word: query, from } : { word: query };
  let { data, error } = await supabase.functions.invoke('read-word-preview', { body });
  if (error && isNetworkFailure(error)) {
    // read only: one automatic retry after 1.5 s
    await new Promise((resolve) => setTimeout(resolve, 1500));
    ({ data, error } = await supabase.functions.invoke('read-word-preview', { body }));
    if (error && isNetworkFailure(error)) throw networkError('preview', error);
  }
  if (error) throw new Error(error.message);
  if (!data?.ok) throw new Error(String(data?.error ?? 'read-word-preview failed'));
  // D10 25.10.2026 (agreed): the server returns the cards the audit would
  // make (same rule functions as the pipeline). The first card is shown, all
  // of them are listed under it ("variants"). An older server without cards
  // -> the first article as before.
  if (Array.isArray(data.cards) && data.cards.length > 0) {
    const variants = data.cards.map((card: any, index: number) => previewFromCard(card, index, data));
    return { ...variants[0], variants };
  }
  // a reverse search without an exact Lexin match: nothing to show
  if (from) return null;
  const article = data.ordbokene?.articles?.[0] ?? null;
  const pos = article?.pos ?? data.lexin?.entries?.[0]?.pos ?? '';
  const lexinEntry = (data.lexin?.entries ?? []).find((e: any) => e.pos && e.pos === pos)
    ?? data.lexin?.entries?.[0] ?? null;
  const rows: V2FormRow[] = (article?.forms ?? []).map((form: any) => ({
    lexeme_id: 'preview',
    form_key: form.form_key,
    primary_values: form.primary_values,
    alternative_values: form.alternative_values,
    accepted_articles: article.accepted_articles ?? [],
    regularity_marker: 'unknown',
    display_order: form.display_order,
  }));
  const forms = buildV2Bundles(rows).get('preview');
  return {
    word: article?.lemma ?? data.word,
    lemma: article?.lemma ?? data.word,
    pos,
    type: PREVIEW_POS_LABEL[pos] ?? pos,
    category: pos,
    ua: (lexinEntry?.uk ?? []).slice(0, 3).join(', '),
    en: (lexinEntry?.en ?? []).slice(0, 3).join(', '),
    verb_forms: forms?.verb_forms ?? null,
    noun_forms: forms?.noun_forms ?? null,
    adjective_forms: forms?.adjective_forms ?? null,
    form_primary: forms?.form_primary ?? {},
    form_alternatives: forms?.form_alternatives ?? {},
    accepted_articles: forms?.accepted_articles ?? article?.accepted_articles ?? [],
    has_form_alternatives: forms?.has_form_alternatives ?? false,
    forms_read_model: forms?.forms_read_model ?? null,
    regularity_marker: forms?.regularity_marker ?? 'unknown',
    notes: (article?.definitions ?? []).join('\n'),
    previewSource: {
      ordbokene: data.ordbokene?.status ?? 'error',
      lexin: data.lexin?.status ?? 'error',
      articleId: article?.article_id ?? null,
      moreArticles: Math.max(0, (data.ordbokene?.articles?.length ?? 0) - 1) + (data.ordbokene?.more_articles ?? 0),
    },
  };
}

// D10 25.10.2026: the form keys of a preview card whose values equal the asked
// word (the matched form, or the lemma itself). Read only; empty when unknown.
function previewMatchedFormKeys(card: any, data: any): string[] {
  const asked = normalizeLexemeSearchKey(String(card?.matched_form ?? card?.lemma ?? data?.word ?? '').replace(/^å\s+/i, ''));
  if (!asked) return [];
  const keys: string[] = [];
  for (const form of (card?.forms ?? []) as any[]) {
    const values = [...(form?.primary_values ?? []), ...(form?.alternative_values ?? [])]
      .map((v: any) => normalizeLexemeSearchKey(String(v ?? '').replace(/^å\s+/i, '')));
    if (values.includes(asked) && form?.form_key) keys.push(String(form.form_key));
  }
  return [...new Set(keys)];
}

// One preview card (shape of a word card, forms through the same read model
// as the database forms). No translation (Lexin cannot tell the card) -> the
// explanation of its own article is shown instead.
function previewFromCard(card: any, index: number, data: any): any {
  const id = `preview-${index}`;
  const rows: V2FormRow[] = (card.forms ?? []).map((form: any) => ({
    lexeme_id: id,
    form_key: form.form_key,
    primary_values: form.primary_values,
    alternative_values: form.alternative_values,
    accepted_articles: card.accepted_articles ?? [],
    regularity_marker: 'unknown',
    display_order: form.display_order,
  }));
  const forms = buildV2Bundles(rows).get(id);
  const pos = String(card.pos ?? '');
  return {
    variantIndex: index,
    // D10 25.10.2026: the asked word is a form of this card (tørker -> tørke);
    // the list row shows "tørker → tørke" like the database matches
    matchedForm: card.matched_form ?? null,
    // D10 25.10.2026 (agreed): which form of the card matched (for the list
    // row label "bar (imperativ) → bare"); taken from the card's own forms
    matchedFormKeys: previewMatchedFormKeys(card, data),
    word: card.lemma ?? data.word,
    lemma: card.lemma ?? data.word,
    pos,
    type: PREVIEW_POS_LABEL[pos] ?? pos,
    category: pos,
    ua: (card.translation?.uk ?? []).join(', '),
    en: (card.translation?.en ?? []).join(', '),
    verb_forms: forms?.verb_forms ?? null,
    noun_forms: forms?.noun_forms ?? null,
    adjective_forms: forms?.adjective_forms ?? null,
    form_primary: forms?.form_primary ?? {},
    form_alternatives: forms?.form_alternatives ?? {},
    accepted_articles: forms?.accepted_articles ?? card.accepted_articles ?? [],
    has_form_alternatives: forms?.has_form_alternatives ?? false,
    forms_read_model: forms?.forms_read_model ?? null,
    regularity_marker: forms?.regularity_marker ?? 'unknown',
    notes: (card.definitions ?? []).join('\n'),
    definitionShort: String(card.definitions?.[0] ?? '').slice(0, 60),
    previewSource: {
      ordbokene: data.ordbokene?.status ?? 'error',
      lexin: card.translation?.status === 'lexin' ? 'found' : 'not_found',
      naob: card.source === 'naob',
      articleId: card.article_id ?? null,
      moreArticles: 0,
    },
  };
}

export async function addPreviewWordViaAppsScript(_preview: any) {
  // enrich-word was deleted — preview-based word creation is no longer
  // available. Words are enriched via the B-pipeline (Ordbokene/NAOB)
  // after analyze-text runs.
  return { ok: false, message: 'Word preview creation is unavailable. Words are enriched automatically by the background pipeline.' };
}
// ============================================================
// Public: job progress polling (for the ⏳/✅ icon on the reading screen)
// ============================================================

interface JobStatusContractResponse {
  ok: boolean;
  status: 'processing' | 'completed' | 'needs_manual_review';
  ready: boolean;
  execution_state:
    | 'pending'
    | 'running'
    | 'completed'
    | 'failed'
    | 'needs_manual_review';
  quality_state:
    | 'ready'
    | 'provisional'
    | 'needs_review'
    | 'blocked'
    | null;
  learner_ready: boolean;
  summary: any;
  progress: any;
  chain_progress?: Array<{
    chain_index: number;
    chain_key: string;
    display_label: string;
    done_count: number;
    total_count: number;
    is_current: boolean;
    is_complete: boolean;
  }>;
  quality?: any;
  items?: any[];
  // D10 25.10.2026 (point 4): words "for review" of a completed job
  review_items?: Array<{ kind: string; word: string | null; pos: string | null; code: string | null }>;
}

async function invokeJobStatus(
  jobId: string,
  includeChainProgress = false,
  includeItems = true,
): Promise<JobStatusContractResponse> {
  const { data, error } = await supabase.functions.invoke(
    'get-job-status',
    {
      body: {
        job_id: jobId,
        include_chain_progress: includeChainProgress,
        include_items: includeItems,
      },
    },
  );
  if (error) {
    throw new Error(error.message || 'get-job-status failed');
  }
  if (!data?.ok) {
    throw new Error(data?.error || 'get-job-status returned not ok');
  }
  return data as JobStatusContractResponse;
}

// Progress is read through the owner-checked Edge Function. The mobile
// client no longer calls privileged/direct database RPCs.
export async function getJobProgress(jobId: string): Promise<any> {
  const response = await invokeJobStatus(jobId);
  return response.progress;
}

// Chain progress follows the same ownership boundary.
export async function getJobChainProgress(jobId: string): Promise<Array<{
  chain_index: number;
  chain_key: string;
  display_label: string;
  done_count: number;
  total_count: number;
  is_current: boolean;
  is_complete: boolean;
}>> {
  const response = await invokeJobStatus(jobId, true);
  return response.chain_progress || [];
}

// Execution and linguistic quality are separate. Compatibility field
// status becomes completed only when the completion contract says the
// result is learner-ready.
export async function getJobStatus(
  jobId: string,
  includeItems = true,
): Promise<JobStatusContractResponse> {
  return invokeJobStatus(jobId, false, includeItems);
}

// D10 10.11.2026 (D10_job_problems_v1): problem words of a job with the reason
// (no translation, no example, AI rejected, not confirmed by a dictionary ...).
// C-1201-08: v2 adds is_final (hopeless items, hidden behind the "show final" checkbox); v1 while v2 is not there.
export async function getJobProblemItems(jobId: string): Promise<Array<{
  lemma: string; kind: string; reason: string; detail: string | null; lexeme_id: string | null; is_final?: boolean;
}>> {
  const v2 = await supabase.rpc('get_job_problem_items_v2', { p_job_id: jobId });
  if (!v2.error) return (v2.data ?? []) as any[];
  console.warn('[job problems] v2 failed, using v1', v2.error.message);
  const { data, error } = await supabase.rpc('get_job_problem_items_v1', { p_job_id: jobId });
  if (error) throw new Error(error.message);
  return (data ?? []) as any[];
}

// D10 25.10.2026 (agreed, point 4): learning cards without a translation or
// without an example (reading mode, "problem words"). legacy = old records
// with an unknown part of speech (they go to the database audit).
// D10 27.10.2026 (D10_synonym_child_job_v1): v2 adds the cards made from NAOB
// synonym candidates without family 360 / own synonyms (deferred_by_policy).
// D10 23.11.2026 (C-1123-15): v5 with a group. 'main' = old problems + no_translated_example (a card with examples,
// none translated - enrichment fixes it); 'sentences' = only untranslated_sentences (a translated example exists, some
// other sentence has none - read only until source examples are translated).
// C-1201-08: v6 hides final (hopeless) cards unless includeFinal; is_final marks them. v5 while v6 is not there.
export async function getProblemCardsFromSupabase(limit = 300, offset = 0, group: 'main' | 'sentences' = 'main',
  includeFinal = false): Promise<Array<{
  lexeme_id: string; lemma: string; pos: string | null; display_form: string | null; homograph_key: string;
  missing_translation: boolean; missing_example: boolean; review_reason: string | null; legacy: boolean;
  deferred_by_policy?: boolean; deferred_facets?: string[] | null;
  synonym_status?: string | null; synonym_checked_at?: string | null;
  no_translated_example?: boolean; untranslated_sentences?: boolean; is_final?: boolean;
}>> {
  const v6 = await supabase.rpc('d10_problem_cards_v6', { p_limit: limit, p_offset: offset, p_group: group,
    p_include_final: includeFinal });
  if (!v6.error) return (v6.data ?? []) as any[];
  console.warn('[problem cards] v6 failed, using v5', v6.error.message);
  const { data, error } = await supabase.rpc('d10_problem_cards_v5', { p_limit: limit, p_offset: offset, p_group: group });
  if (error) throw new Error(error.message);
  return (data ?? []) as any[];
}

// C-1201-08: all cards of the group and how many of them are final (one call); null when v5 of the count is not there
export async function getProblemCardsCountsFromSupabase(group: 'main' | 'sentences' = 'main'): Promise<{ total: number; final: number } | null> {
  const { data, error } = await supabase.rpc('d10_problem_cards_count_v5', { p_group: group });
  if (error) { console.warn('[problem cards] counts failed', error.message); return null; }
  return { total: Number((data as any)?.total ?? 0), final: Number((data as any)?.final ?? 0) };
}

// D10 25.10.2026: the real number of problem cards for the button (max 1000).
export async function getProblemCardsCountFromSupabase(group: 'main' | 'sentences' = 'main'): Promise<number | null> {
  const { data, error } = await supabase.rpc('d10_problem_cards_count_v4', { p_group: group });
  if (error) { console.warn('[problem cards] count failed', error.message); return null; }
  return Number(data ?? 0);
}

// C-1206-03 (decided 06.12.2026): words / expressions whose latest analysis ended with a source that did not answer
// after its attempts (SOURCE_CHECK_INCOMPLETE; never read as "not in the source"). Re-run = an ordinary analysis.
export type SourceIncompleteUnit = {
  unit_text: string; unit_kind: 'word' | 'expression' | string; pos: string | null; lexeme_id: string | null;
  sources: string[] | null; last_job_id: string | null; updated_at: string | null;
};
export async function getSourceIncompleteUnitsFromSupabase(limit = 300): Promise<SourceIncompleteUnit[]> {
  const { data, error } = await supabase.rpc('d10_source_incomplete_units_v1', { p_limit: limit, p_offset: 0 });
  if (error) throw new Error(error.message);
  return (data ?? []) as SourceIncompleteUnit[];
}

// D10 28.10.2026 (D10_synonym_expressions_v1): NAOB synonyms that did not get
// a card (not dispatched, or the child job ended without a card / catalog
// entry). One row per synonym text; candidate_ids are used for the re-run.
export type SynonymProblem = {
  target_text: string; target_kind: 'lexeme' | 'expression' | string; reason: string;
  root_lemmas: string[] | null; naob_glosses: string[] | null; candidate_ids: string[];
  child_job_id: string | null; updated_at: string | null;
};
export async function getSynonymProblemsFromSupabase(limit = 300): Promise<SynonymProblem[]> {
  const pageSize = Math.min(1000, Math.max(1, limit));
  const found = new Map<string, SynonymProblem>();
  for (let offset = 0; ; offset += pageSize) {
    const { data, error } = await supabase.rpc('d10_synonym_unresolved_v2', { p_limit: pageSize, p_offset: offset });
    if (error) throw new Error(error.message);
    const rows = (data ?? []) as SynonymProblem[];
    for (const row of rows) found.set(`${row.target_kind}:${row.target_text}`, row);
    if (rows.length < pageSize) break;
  }
  return [...found.values()];
}
// The chosen synonyms go to a synonym child job again (same limits as always).
export async function rerunSynonymCandidates(candidateIds: string[]): Promise<{
  ok: boolean; reset?: number; error?: string;
  dispatch?: { child_job_ids?: string[]; daily_limit_reached?: boolean } | null;
}> {
  const { data, error } = await supabase.rpc('d10_synonym_rerun_v1', { p_candidate_ids: candidateIds });
  if (error) throw new Error(error.message);
  return (data ?? { ok: false }) as any;
}

// C-1201-09 (decided 02.12.2026): no child jobs. The manual run of parked synonyms is an ordinary analysis of their
// target words (started by the app); this marks the candidates with that job so they are recorded when it ends.
export async function markSynonymsRerunByAnalysis(candidateIds: string[], jobId: string): Promise<{
  ok: boolean; marked?: number; error?: string;
}> {
  const { data, error } = await supabase.rpc('d10_synonym_rerun_by_analysis_v1', { p_candidate_ids: candidateIds, p_job_id: jobId });
  if (error) throw new Error(error.message);
  return (data ?? { ok: false }) as any;
}

export async function getLearningWords() {
  return getLearningWordsFromSupabase();
}

export async function saveReview(payload: any) {
  return saveReviewToSupabase(payload);
}
