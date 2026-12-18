import { completeHomonymAnswer } from './homonym-answer.ts';
import { linguisticText, pairLexinExample, lexinExampleEvidence } from '../_shared/example-evidence.ts';
// C-1123-47: an unchanged sentence keeps its AI translation when the examples are rewritten
import { carryLexinAiTranslations } from '../_shared/lexin-ai-translation-carry.ts';
import { carryLexinOrder } from '../_shared/lexin-order.ts';   // C-1216-18
import { basePosAnyToken } from '../_shared/part-of-speech.ts';
import { lexinLemmaKey } from '../_shared/lexin-lemma.ts';
import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { parseLexinMorphology, cardFormWords, lexinEntryFitsCard } from '../_shared/d10-lexin-homograph-forms.ts';
import { lexinCardForms } from '../_shared/d10-lexin-card-forms.ts';
// C-1117-34: Lexin expressions inside an entry paired with their own translations
import { pairLexinIdioms } from '../_shared/lexin-idiom-pairs.ts';
import { assignLexinEntries, cardLexinPlan, type SenseCard, type SenseEntry } from '../_shared/d10-lexin-sense.ts';   // C-1211-02 (replaces selectR9Entries here)
import { articleExplanations } from '../_shared/d10-homograph-cards.ts';
import { cleanTranslationSenseGroups, cleanTranslationText } from '../_shared/lexin-translation-text.ts';
import { cleanLexinDefinitionText } from '../_shared/lexin-definition-text.ts';
import { lexinGender } from '../_shared/lexin-morphology.ts';   // C-1218-28
import { parseIdiomText } from '../_shared/lexin-idiom-text.ts';   // C-1218-31
// C-1218-30: the version of the code is in every answer, so a check can see which version runs (two deploys were missed 18.12)
export const LEXIN_WORKER_VERSION = 'C-1218-32';
// D10 07.11.2026 (agreed, D10_lexin_ru_fallback_v1): English of the Russian
// Lexin when the Ukrainian Lexin has no entry of this headword.
import { englishFallback, lexinNodes, lexinUrl, LEXIN_RU_LANG, LEXIN_UK_LANG } from '../_shared/d10-lexin-ru.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
};

const LEXIN_SOURCE = 'lexin';
const LEXIN_BASE_URL = 'https://editorportal.oslomet.no/api/v1/findwords';

function jsonResponse(body: unknown, status = 200): Response {
  // C-1218-30: every object answer names the version of the code that made it
  const stamped = body && typeof body === 'object' && !Array.isArray(body) ? { ...(body as Record<string, unknown>), worker_version: LEXIN_WORKER_VERSION } : body;
  return new Response(JSON.stringify(stamped, null, 2), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json; charset=utf-8' },
  });
}

function safeStringify(value: unknown): string {
  try {
    if (value instanceof Error) return value.message;
    if (typeof value === 'string') return value;
    return JSON.stringify(value, null, 2);
  } catch {
    return String(value);
  }
}

function normalizeKey(value: string): string {
  return value.toLowerCase().trim().replace(/\s+/g, ' ');
}

// Parse E-idi: "legge merke til (observere, se)"
// → { expressionText: "legge merke til", gloss: "observere, se", glossTerms: ["observere","se"] }
// C-1218-31: parseIdiomText moved to _shared/lexin-idiom-text.ts (one parser for the worker and the Russian fallback)

type LexinEntry = {
  id: number;
  sub_id: number;
  type: string;
  text: string;
  index: number | null;
  pri_id?: number | null;
};

// ============================================================================
// ФИКС v4 (10.07.2026 — найдено через сырой JSON-ответ Lexin для "bestå"):
//
// Lexin НЕ возвращает массив групп-по-смыслам, как предполагала вся
// предыдущая версия parser'а. "result" — это массив из ОДНОЙ секции, а
// внутри неё — ПЛОСКИЙ список записей вперемешку для НЕСКОЛЬКИХ разных
// словарных статей (разных "id"), включая статьи слов, вообще не
// совпадающих с искомой леммой (Lexin подмешивает fuzzy/похожие по
// написанию результаты — напр. на запрос "bestå" пришли ещё статьи
// "vare", "omfatte", "hangle", "stryke", "sikkert").
//
// Поэтому: сначала группируем весь плоский список по "id" в
// Map<id, entries[]>, и только затем для каждой такой "суб-статьи"
// отдельно проверяем совпадение и собираем переводы/определения/примеры.
// source_entry_id для каждой конкретно записи берётся с неё самой (e.id).
//
// ПОДТВЕРЖДЕНО НА ЖИВЫХ ДАННЫХ (15.07.2026, dry-run "bestå"):
// entries_skipped_no_match = 5, matched_entry_ids = [47750, 402].
// ============================================================================

function groupEntriesById(flatEntries: LexinEntry[]): Map<number, LexinEntry[]> {
  const byId = new Map<number, LexinEntry[]>();
  for (const e of flatEntries) {
    if (e.id == null) continue;
    if (!byId.has(e.id)) byId.set(e.id, []);
    byId.get(e.id)!.push(e);
  }
  return byId;
}

function entriesOfType(bucket: LexinEntry[], ...types: string[]): LexinEntry[] {
  return bucket.filter((e) => types.includes(e.type));
}

// ФИКС (найдено 10.07.2026 через сравнение с сайтом lexin.oslomet.no):
// физический порядок появления записей в плоском "result" НЕ совпадает с
// порядком, который сам Lexin показывает как основной/первый на своём
// сайте. Настоящий порядок релевантности хранится отдельно, в поле
// верхнего уровня "resArray" — {"0":{"id":402},"1":{"id":47750},...},
// где числовой ключ — позиция статьи на сайте.
function extractEntryOrderFromResArray(rawData: any): Map<number, number> {
  const resArray = rawData?.resArray;
  const orderMap = new Map<number, number>();
  if (resArray && typeof resArray === 'object') {
    for (const [key, val] of Object.entries(resArray)) {
      const idx = Number(key);
      const id = (val as any)?.id;
      if (Number.isFinite(idx) && typeof id === 'number') {
        if (!orderMap.has(id) || idx < (orderMap.get(id) as number)) {
          orderMap.set(id, idx);
        }
      }
    }
  }
  return orderMap;
}

// D10 25.10.2026 (agreed): the Lexin translation text functions (FIX v6,
// v11, v12 and the `|` ranking: isUkrainianInfinitiveToken ...
// cleanTranslationSenseGroups) were MOVED unchanged to
// _shared/lexin-translation-text.ts (imported above), so the Read mode
// preview uses exactly the same parsing.

// ФИКС v5 (11.07.2026 — подтверждено диагностикой для `nå`):
// прежняя проверка `v.includes('verb')` ошибочно классифицировала
// `adverb` как `verb`. POS сопоставляется по точным значениям и целым
// токенам. Статьи с одинаковой леммой, но разной частью речи (омонимы:
// virke-дієслово vs virke-іменник) различаются через E-kat/N-kat.
// C-1116-14 (step 3b): the shared table (_shared/part-of-speech.ts), matched the same way as before:
// the whole label, then any whole word of it.
function normalizePos(value: string | null | undefined): string | null {
  return basePosAnyToken(value);
}

function collectRawPosSignals(bucket: LexinEntry[]): Array<{
  type: string;
  text: string;
  sub_id: number | null;
  index: number | null;
}> {
  const explicitTypes = new Set([
    'E-kat', 'N-kat', 'B-kat',
    'E-pos', 'N-pos', 'B-pos',
    'E-gram', 'N-gram', 'B-gram',
    'E-ordklasse', 'N-ordklasse', 'B-ordklasse',
  ]);

  return bucket
    .filter((e) => {
      const type = String(e.type ?? '');
      return explicitTypes.has(type) || /(?:^|[-_])(kat|pos|gram|ordklasse)(?:$|[-_])/i.test(type);
    })
    .map((e) => ({
      type: String(e.type ?? ''),
      text: String(e.text ?? '').trim(),
      sub_id: e.sub_id ?? null,
      index: e.index ?? null,
    }));
}

// D10 07.11.2026: lang / includeEng parameters; the default call is exactly
// the old Ukrainian request (bokmål-ukrainsk + includeEngLang=1).
async function fetchLexin(query: string, lang: string = LEXIN_UK_LANG, includeEng = true): Promise<{ ok: boolean; data: unknown; url: string }> {
  const url = lexinUrl(LEXIN_BASE_URL, query, lang, includeEng);

  const response = await fetch(url, {
    method: 'GET',
    headers: {
      Accept: 'application/json, text/plain, */*',
      'Accept-Language': 'uk-UA,uk;q=0.9,en-US;q=0.8,en;q=0.7',
      Origin: 'https://lexin.oslomet.no',
      Referer: 'https://lexin.oslomet.no/',
      'Cache-Control': 'no-cache',
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
    },
  });

  if (!response.ok) {
    const body = await response.text().catch(() => '');
    throw new Error(`Lexin HTTP ${response.status}: ${body.slice(0, 200)}`);
  }

  const text = await response.text();
  if (!text || text.length < 5 || text === '[]' || text === '{}') {
    return { ok: false, data: null, url };
  }
  return { ok: true, data: JSON.parse(text), url };
}

// C-1211-02: the own explanations of the card's active bm Ordbøkene articles (the morphology bindings, the cached
// article JSON). null when the bindings or an article could not be read - the sense of this card is then unknown.
async function cardExplanations(supabase: any, lexemeId: string): Promise<string[] | null> {
  const bindings = await supabase.rpc('d10_basis_read_v1', { p_kind: 'morph_bindings', p_args: { lexeme_id: lexemeId } });
  if (bindings.error) return null;
  const ids = ((bindings.data?.rows ?? []) as any[]).filter((r) => r.dictionary_code === 'bm').map((r) => Number(r.article_id))
    .filter((n) => Number.isInteger(n));
  if (ids.length === 0) return null;
  const { data, error } = await supabase.from('ordbokene_article_cache').select('article_id,payload')
    .eq('dictionary_code', 'bm').in('article_id', ids);
  if (error || (data ?? []).length !== new Set(ids).size) return null;
  const articles = (data as any[]).map((a) => articleExplanations(a.payload?.body?.definitions));
  return articles.every((definitions) => definitions.length > 0) ? articles.flat() : null;
}

serve(async (req) => {
  try {
    if (req.method === 'OPTIONS') return jsonResponse({ ok: true });
    if (req.method !== 'POST') return jsonResponse({ ok: false, error: 'Use POST' }, 405);

    const body = await req.json().catch(() => ({}));

    const lexemeId: string | null = body.lexeme_id ?? null;
    const expressionId: string | null = body.expression_id ?? null;
    let lemma: string | null = body.lemma ? normalizeKey(String(body.lemma)) : null;

    let explicitPos: string | null = body.pos ? String(body.pos) : null;
    const dryRun = body.dry_run !== false;
    const allowUnknownPos = Boolean(body.allow_unknown_pos ?? false);
    const freshSince = typeof body.fresh_since === 'string' && Number.isFinite(Date.parse(body.fresh_since))
      ? body.fresh_since : null;

    if (!lemma) return jsonResponse({ ok: false, error: 'lemma is required' }, 400);
    if (!lexemeId && !expressionId) {
      return jsonResponse({ ok: false, error: 'lexeme_id or expression_id is required' }, 400);
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    if (!supabaseUrl || !serviceRoleKey) {
      return jsonResponse({ ok: false, error: 'Missing env vars' }, 500);
    }

    const supabase = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false },
    });

    // ФИКС: auto-resolve pos из lexemes.pos, если не передан явно в body —
    // нужен для POS-фильтра однословных совпадений (E-lem-путь) ниже.
    if (lexemeId) {
      const { data: lexemeRow, error: lexemeLookupError } = await supabase
        .from('lexemes')
        .select('lemma, pos')
        .eq('id', lexemeId)
        .maybeSingle();

      if (lexemeLookupError) {
        return jsonResponse({ ok: false, stage: 'load_lexeme', error: safeStringify(lexemeLookupError) }, 500);
      }

      if(!lexemeRow) return jsonResponse({ok:false,error:'LEXEME_IDENTITY_MISSING'},404);
      if(explicitPos && normalizePos(explicitPos)!==normalizePos(lexemeRow.pos))
        return jsonResponse({ok:false,error:'LEXEME_POS_IDENTITY_MISMATCH'},409);

      // lexeme_id — источник истины. Это защищает от повреждённой UTF-8
      // строки в body (например best� вместо bestå) и от случайной леммы.
      if (lexemeRow?.lemma) lemma = normalizeKey(String(lexemeRow.lemma));
      if (!explicitPos && lexemeRow?.pos) explicitPos = String(lexemeRow.pos);
    }

    // ФИКС v10 (15.07.2026 — defense-in-depth по итогам обсуждения
    // "смешения lem-match и idi-match записи на один expression_id").
    //
    // До этого фикса expression_id не сверялся с БД вообще: после удаления
    // старого блока авто-резолва root_lemma (v9) body.lemma использовалась
    // как есть, без проверки, что она реально принадлежит указанному
    // expression_id. Штатный вызывающий код (job-enrichment-batch-worker)
    // всегда передаёт lemma = normalized_lemma именно этого expression_id
    // — рассинхрон невозможен при нормальной работе пайплайна. Но это
    // делает функцию хрупкой к двум реальным сценариям, оба уже
    // встречались в этой сессии:
    //   (а) expression_id, для которого в expression_catalog нет строки
    //       (найдено на живых данных: "ta til" из тестового job'а,
    //       expression_id e370ff2c-... — 11 таких "осиротевших" items
    //       подтверждено в lexeme_processing_items);
    //   (б) ручной/отладочный вызов с намеренно или случайно неверной
    //       lemma в body — раньше ничем не проверялся.
    //
    // Симметрично lexeme_id (см. блок выше): expression_catalog — источник
    // истины. lemma из БД имеет приоритет над body.lemma. Если строки нет
    // вовсе — функция отказывает явно и до похода в Lexin, а не тратит
    // внешний вызов впустую и не пишет что-либо от чужого имени.
    if (expressionId) {
      const { data: expressionRow, error: expressionLookupError } = await supabase
        .from('expression_catalog')
        .select('lemma')
        .eq('id', expressionId)
        .maybeSingle();

      if (expressionLookupError) {
        return jsonResponse({ ok: false, stage: 'load_expression', error: safeStringify(expressionLookupError) }, 500);
      }

      if (!expressionRow) {
        return jsonResponse({
          ok: true,
          skipped: true,
          reason: 'expression_id_not_found',
          detail: 'No row in expression_catalog for this expression_id — nothing to look up or write to.',
          expression_id: expressionId,
          lemma_from_body: lemma,
        });
      }

      lemma = normalizeKey(String(expressionRow.lemma));
    }

    const requestedPos = normalizePos(explicitPos);

    // D10 stage D3 (agreed 14.10.2026): when the lexeme has a homograph card
    // of the same lemma and POS (rule R9: bok I "book" / bok II "beech"), a
    // Lexin entry belongs to this card only if its inflection (E-mor) matches
    // the card's forms. An entry without inflection is not taken: the card
    // gets its translation from AI with the definition of its own article.
    // Lexemes without a homograph card are unchanged.
    let homographCardForms: Set<string> | null = null;
    if (lexemeId && lemma && explicitPos) {
      const { data: siblings, error: siblingError } = await supabase
        .from('lexemes')
        .select('id')
        .eq('lemma', lemma)
        .eq('pos', explicitPos)
        .neq('id', lexemeId)
        .limit(1);
      if (siblingError) {
        return jsonResponse({ ok: false, stage: 'load_homograph_cards', error: safeStringify(siblingError) }, 500);
      }
      if ((siblings ?? []).length > 0) {
        const { data: formValues, error: formError } = await lexinCardForms(supabase, lexemeId, freshSince);
        if (formError) {
          return jsonResponse({ ok: false, stage: 'load_homograph_card_forms', error: safeStringify(formError) }, 500);
        }
        homographCardForms = cardFormWords((formValues as string[] | null) ?? []);
      }
    }

    // ============================================================================
    // ФИКС v9 (15.07.2026 — убран root_lemma/root_word как обязательный
    // указатель "в какой статье искать").
    //
    // ПРИЧИНА: root_lemma — служебное поле для семей 360° (группировка
    // "ta", "ta til", "ta opp"... вокруг общего корня), созданное ИМЕННО
    // для этой цели. Использовать его как обязательный входной параметр
    // для Lexin-поиска было категориальной ошибкой: 765 выражений, у
    // которых 360°-группировка ещё не проставила root_lemma (в основном —
    // Gemini-сгенерированные "выражения", у которых по построению нет
    // корневой статьи), автоматически лишались перевода вовсе, хотя их
    // LEMMA была на месте и её можно было просто передать в Lexin.
    //
    // РЕШЕНИЕ (по итогам обсуждения 15.07.2026): не подгонять Lexin под
    // нашу структуру данных через root_lemma как жёсткий указатель, откуда
    // искать, а честно спрашивать Lexin по LEMMA (как и для обычных слов)
    // и принимать любой ответ как есть. Технически: queryWord = lemma
    // всегда, без root_word.
    //
    // Внутри каждой статьи, которую вернёт Lexin на этот запрос, ищем ОБА
    // типа совпадения независимо друг от друга:
    //   - E-lem/N-lem === lemma → однословное совпадение — переводы из
    //     Ukr-lem/B-lem/Ukr-def (как раньше в LEXEME MODE).
    //   - E-idi === lemma → устойчивое выражение найдено ВНУТРИ чьей-то
    //     статьи — переводы из Ukr-idi/B-idi (как раньше в EXPRESSION
    //     MODE, но без необходимости заранее знать, чья это статья).
    //
    // Если Lexin вернул статью и там нашлось совпадение (любого из двух
    // типов) — записываем настоящий словарный перевод. Если нет ни того,
    // ни другого — пусто, кандидат идёт на AI fallback дальше по
    // пайплайну. Симметрично и для лексем, и для выражений: единственный
    // критерий — нашёл Lexin или нет.
    //
    // ПОСЛЕДСТВИЕ, ПРИНЯТОЕ ОСОЗНАННО: раньше explicit root_word
    // ГАРАНТИРОВАННО указывал верную статью для поиска E-idi. Теперь для
    // многословных выражений результат зависит от того, вернёт ли Lexin
    // САМ хоть одну релевантную статью на запрос полной фразой (его
    // собственный fuzzy-поиск). Часть выражений, находившихся раньше
    // гарантированно через root_lemma, теперь могут не найтись — это цена
    // простоты и честности подхода "спросили — приняли ответ как есть"
    // вместо "подгоняем запрос под свою модель данных".
    // ============================================================================

    const queryWord = lemma;

    // C-1117-17 (agreed 17.11.2026): within a job (fresh_since = job start) the answer the source check saved in the
    // Lexin response cache is used instead of asking Lexin again; a fresh answer is kept there too

    let lexin: { ok: boolean; data: unknown; url: string; cached?: boolean } | null = null;
    if (freshSince) {
      const { data: cached, error: cacheError } = await supabase.rpc('d10_lexin_cache_get_v1', {
        p_query: queryWord, p_lang: LEXIN_UK_LANG, p_include_eng: true, p_fresh_since: freshSince,
      });
      if (cacheError) console.warn('lexin-enrichment-worker: Lexin cache read failed', queryWord, cacheError.message);
      else if (cached && (!homographCardForms || completeHomonymAnswer(cached))) lexin = { ok: true, data: cached, url: lexinUrl(LEXIN_BASE_URL, queryWord, LEXIN_UK_LANG, true), cached: true };
    }
    if (!lexin) {
      lexin = await fetchLexin(queryWord);
      if (homographCardForms && !completeHomonymAnswer(lexin.data)) {
        return jsonResponse({ ok: false, stage: 'lexin_r9_source_read', error: 'SOURCE_CHECK_INCOMPLETE' }, 503);
      }
      if (lexin.ok && lexin.data) {
        const { error: putError } = await supabase.rpc('d10_lexin_cache_put_v1', {
          p_query: queryWord, p_lang: LEXIN_UK_LANG, p_include_eng: true, p_response: lexin.data,
        });
        if (putError) console.warn('lexin-enrichment-worker: Lexin cache write failed', queryWord, putError.message);
      }
    }
    // D10 07.11.2026 (agreed, D10_lexin_ru_fallback_v1): the Ukrainian Lexin
    // gave nothing -> the Russian Lexin may still give English (below). Only
    // when that gives nothing either is the old "no results" answer returned.
    let ruData: any = null;
    let ruUrl: string | null = null;
    let ruError: string | null = null;
    const loadRu = async () => {
      if (ruUrl !== null || ruError !== null) return;
      try {
        const ru = await fetchLexin(queryWord, LEXIN_RU_LANG, false);
        ruUrl = ru.url;
        ruData = ru.ok ? ru.data : null;
      } catch (error) {
        ruError = safeStringify(error);
      }
    };
    if (!lexin.ok || !lexin.data) {
      await loadRu();
      const ruRows = ruData ? englishFallback(lexinNodes(ruData), normalizeKey(lemma), requestedPos,
        { cardForms: homographCardForms, allowUnknownPos }) : [];
      if (!ruRows.length) {
        return jsonResponse({
          ok: true, skipped: true,
          reason: 'Lexin returned no results',
          lemma, url: lexin.url,
          ru_fallback: { url: ruUrl, error: ruError, english_rows: 0 },
        });
      }
    }

    const data = (lexin.ok && lexin.data ? lexin.data : { result: [] }) as any;
    const result = data?.result ?? data?.results ?? data?.data ?? data?.words ?? data;

    const rawSections: LexinEntry[][] = Array.isArray(result) ? result : [];
    const flatEntries: LexinEntry[] = rawSections.flatMap((section) =>
      Array.isArray(section) ? section : [],
    );

    const entryBuckets = groupEntriesById(flatEntries);
    const normalizedLemma = normalizeKey(lemma);
    // C-1117-18 (main sense of the card, agreed 17.11.2026): Lexin's own labels of an entry - hom-N = which homograph
    // (another word with the same spelling), pol-N = which sense of that word - kept on every row of the entry
    const entryLabels = new Map<number, { hom: number | null; pol: number | null }>();
    for (const [id, bucket] of entryBuckets) {
      const kom = entriesOfType(bucket, 'E-kom', 'N-kom').map((e) => String(e.text ?? '')).join(' ');
      const hom = kom.match(/\bhom-(\d+)/);
      const pol = kom.match(/\bpol-(\d+)/);
      entryLabels.set(Number(id), { hom: hom ? Number(hom[1]) : null, pol: pol ? Number(pol[1]) : null });
    }

    const entryOrderFromLexin = extractEntryOrderFromResArray(data);
    let fallbackOrderCounter = 100000;
    const resolveEntryOrder = (entryId: number): number => {
      if (entryOrderFromLexin.has(entryId)) return entryOrderFromLexin.get(entryId)!;
      return fallbackOrderCounter++;
    };

    // ── D10 17.10.2026 (agreed): addition to D3 ────────────────────────────
    // Several Lexin entries fit this card (its article lists both brente and
    // brant): only the entries that do NOT fit a sibling card are taken.
    // All fitting entries shared with a sibling, or none fits -> D3 as is and
    // the card is marked "for review". See _shared/d10-lexin-r9.ts.
    let r9Allowed: Set<number> | null = null;
    let r9Info: Record<string, unknown> | undefined;
    let entriesSkippedR9 = 0;
    // C-1211-02: the stale Lexin rows of this card are cleaned up only after a complete decision; an entry held as
    // ambiguous / insufficient keeps its rows here and the cleanup of this card is skipped in this pass
    let r9CleanupAllowed = true;
    if (homographCardForms && lexemeId && !expressionId) {
      const { data: siblingRows, error: siblingRowsError, count: siblingCount } = await supabase
        .from('lexemes').select('id', { count: 'exact' }).eq('lemma', lemma).eq('pos', explicitPos).neq('id', lexemeId);
      if (siblingRowsError) {
        return jsonResponse({ ok: false, stage: 'load_r9_siblings', error: safeStringify(siblingRowsError) }, 500);
      }
      if (!siblingRows?.length || siblingRows.length !== siblingCount) {
        return jsonResponse({ ok: false, stage: 'load_r9_siblings', error: 'Incomplete homonym group' }, 503);
      }
      // C-1211-02: every homonym card of this lemma + POS with its forms and its own article explanations (an article
      // that could not be read -> null: an entry that needs the sense of that card is "insufficient", never guessed)
      const senseCards: SenseCard[] = [{ id: lexemeId, forms: homographCardForms, explanations: await cardExplanations(supabase, lexemeId) }];
      for (const sibling of (siblingRows ?? []) as any[]) {
        const { data: values, error: valuesError } = await lexinCardForms(supabase, sibling.id, freshSince);
        if (valuesError) {
          return jsonResponse({ ok: false, stage: 'load_r9_sibling_forms', error: safeStringify(valuesError) }, 500);
        }
        senseCards.push({ id: String(sibling.id), forms: cardFormWords((values as string[] | null) ?? []),
          explanations: await cardExplanations(supabase, String(sibling.id)) });
      }
      const senseEntries: SenseEntry[] = [];
      for (const [entryId, bucket] of entryBuckets) {
        // C-1116-15: "~" (Lexin service mark) removed for the comparison only
        const lemOk = entriesOfType(bucket, 'E-lem', 'N-lem').some((e) => lexinLemmaKey(e.text) === lexinLemmaKey(normalizedLemma));
        const cat = entriesOfType(bucket, 'E-kat', 'N-kat', 'B-kat').find((e) => e.text?.trim())?.text ?? null;
        if (lemOk && !normalizePos(cat)) {
          return jsonResponse({ ok: false, stage: 'lexin_r9_entry_pos', error: 'SOURCE_CHECK_INCOMPLETE' }, 503);
        }
        if (!lemOk || normalizePos(cat) !== requestedPos) continue;
        senseEntries.push({ id: entryId,
          // C-1117-14: new-format entries carry their inflection in N-mor (as N-lem / N-kat / N-def)
          forms: parseLexinMorphology(entriesOfType(bucket, 'E-mor', 'N-mor').map((e) => String(e.text ?? '')).join(' ')),
          definition: entriesOfType(bucket, 'E-def', 'N-def').map((e) => String(e.text ?? '')).join(' ; '),
          examples: entriesOfType(bucket, 'E-eks', 'N-eks', 'E-idi', 'N-idi').map((e) => String(e.text ?? '')).join(' ; ') });
      }
      const decisions = assignLexinEntries(normalizedLemma, senseEntries, senseCards);
      const plan = cardLexinPlan(decisions, lexemeId);
      r9Allowed = plan.allowed;
      r9CleanupAllowed = senseEntries.length > 0 && plan.cleanup;
      r9Info = { status: 'sense_v1', review: plan.review, held: plan.held, decisions };
      if (!dryRun) {
        const { error: markError } = plan.review
          ? await supabase.rpc('d10_record_lexin_r9_review_v1', {
              p_lexeme_id: lexemeId, p_reason: plan.review,
              p_detail: { decisions, held: plan.held, card_forms: [...homographCardForms] } })
          : await supabase.rpc('d10_clear_lexin_r9_review_v1', { p_lexeme_id: lexemeId });
        if (markError) return jsonResponse({ ok: false, stage: 'save_r9_review', error: safeStringify(markError) }, 500);
      }
    }

    const translations: any[] = [];
    const sourceEvidence: any[] = [];
    const definitions: any[] = [];
    const examples: any[] = [];
    const glossCandidates: any[] = [];
    let idiomMatches = 0;
    let lemMatches = 0;

    let entriesSkippedNoMatch = 0;
    let entriesSkippedPosMismatch = 0;
    let entriesSkippedUnknownPos = 0;
    let entriesSkippedHomographForms = 0;
    let entriesMatched = 0;
    const matchedEntryIds: number[] = [];
    const posDebugEntries: Array<Record<string, unknown>> = [];

    for (const [entryId, bucket] of entryBuckets) {
      // ── ПОПЫТКА 1: однословное совпадение (E-lem/N-lem === lemma) ────
      const lemEntries = entriesOfType(bucket, 'E-lem', 'N-lem');
      // C-1116-15: "~" (Lexin service mark) removed for the comparison only
      const hasLemMatch = lemEntries.some((e) => lexinLemmaKey(e.text) === lexinLemmaKey(normalizedLemma));

      // ── ПОПЫТКА 2: выражение внутри этой статьи (E-idi === lemma) ────
      // C-1117-16: new-format entries give their idioms in N-idi (paired with Ukr-idi / B-idi as E-idi)
      const eIdiList = entriesOfType(bucket, 'E-idi', 'N-idi');
      const matchingIdiEntries = eIdiList.filter((e) => {
        if (!e.text?.trim()) return false;
        const parsed = parseIdiomText(e.text);
        return parsed.expressionVariants.some((v) => normalizeKey(v) === normalizedLemma);   // C-1218-31
      });
      const hasIdiMatch = matchingIdiEntries.length > 0;

      if (!hasLemMatch && !hasIdiMatch) {
        entriesSkippedNoMatch++;
        continue;
      }

      // ── Ветка E-lem: обычное словарное совпадение ────────────────────
      if (hasLemMatch) {
        const catEntries = entriesOfType(bucket, 'E-kat', 'N-kat', 'B-kat');
        const rawPosSignals = collectRawPosSignals(bucket);
        const entryPosRaw = catEntries.find((e) => e.text?.trim())?.text ?? null;
        const entryPos = normalizePos(entryPosRaw);

        if (dryRun) {
          posDebugEntries.push({
            entry_id: entryId,
            matched_via: 'lem',
            requested_pos: requestedPos,
            detected_pos: entryPos,
            detected_pos_raw: entryPosRaw,
            raw_pos_signals: rawPosSignals,
            lemma_entries: lemEntries.map((e) => ({ type: e.type, text: e.text, sub_id: e.sub_id ?? null })),
            category_entries: catEntries.map((e) => ({ type: e.type, text: e.text, sub_id: e.sub_id ?? null })),
            all_entry_types: [...new Set(bucket.map((e) => String(e.type ?? '')))].sort(),
            entries_summary: bucket.map((e) => ({ type: e.type, text: e.text, sub_id: e.sub_id ?? null, index: e.index ?? null })),
          });
        }

        let posBlocked = false;
        if (requestedPos && !entryPos && !allowUnknownPos) {
          entriesSkippedUnknownPos++;
          posBlocked = true;
        } else if (requestedPos && entryPos && entryPos !== requestedPos) {
          entriesSkippedPosMismatch++;
          posBlocked = true;
        }

        // C-1211-02: on a homonym card the decision for the whole group (r9Allowed) replaces the per-card form check
        if (!posBlocked && homographCardForms && !r9Allowed) {
          const lexinForms = parseLexinMorphology(
            entriesOfType(bucket, 'E-mor', 'N-mor').map((e) => String(e.text ?? '')).join(' '), // C-1117-14
          );
          if (!lexinEntryFitsCard(lexinForms, homographCardForms)) {
            entriesSkippedHomographForms++;
            posBlocked = true;
          }
        }

        if (!posBlocked && r9Allowed && !r9Allowed.has(entryId)) {
          entriesSkippedR9++;   // D10 17.10.2026: fits the sibling card too
          posBlocked = true;
        }

        if (!posBlocked) {
          entriesMatched++;
          lemMatches++;
          matchedEntryIds.push(entryId);
          // C-1218-28 (D124-a2.2 step 1): the entry's part of speech and, for a noun, its gender with the inflection text it was
          // read from, stored on the entry's translation rows (a Lexin candidate without them waits, see _shared/sense-candidates.ts)
          const entryMorText = entriesOfType(bucket, 'E-mor', 'N-mor').map((m) => String(m.text ?? '').trim()).filter(Boolean).join(' | ') || null;
          // C-1218-29: the basis of the gender is kept too (article = complete; definite_form = one attested gender)
          const entryGender = entryPos === 'noun' ? lexinGender(entryMorText, String(lemEntries[0]?.text ?? lemma).replace(/~/g, '')) : null;
          const entryMorph = { source_pos: entryPos, source_morphology: entryMorText,
            source_gender: entryGender?.gender ?? null, source_gender_basis: entryGender?.gender ? entryGender.basis : null };

          for (const e of entriesOfType(bucket, 'Ukr-lem')) {
            if (!e.text?.trim()) continue;
            const entryIdForRow = e.id ?? entryId;
            const senseGroups = cleanTranslationSenseGroups(e.text);

            senseGroups.forEach((group, senseIndex) => {
              for (const variant of group) {
                translations.push({
                  lexeme_id: lexemeId,
                  expression_id: expressionId,
                  language_code: 'uk',
                  translation: variant,
                  translation_type: expressionId ? 'expression_primary' : 'primary',
                  translation_rank: 0,
                  sense_rank: senseIndex + 1,
                  source: LEXIN_SOURCE,
                  source_node_type: 'Ukr-lem',   // C-1218-32: the Lexin field the row comes from (a word row never comes from an idiom field)
                  confidence: 'high',
                  surface_form: lemEntries[0]?.text ?? lemma,
                  source_entry_id: entryIdForRow,
                  source_sub_id: e.sub_id ?? null,
                  entry_order: resolveEntryOrder(entryIdForRow),
                  ...entryMorph,
                });
              }
            });
          }

          for (const e of entriesOfType(bucket, 'B-lem')) {
            if (!e.text?.trim()) continue;
            const entryIdForRow = e.id ?? entryId;
            const senseGroups = cleanTranslationSenseGroups(e.text);

            senseGroups.forEach((group, senseIndex) => {
              for (const variant of group) {
                translations.push({
                  lexeme_id: lexemeId,
                  expression_id: expressionId,
                  language_code: 'en',
                  translation: variant,
                  translation_type: expressionId ? 'expression_primary' : 'primary',
                  translation_rank: 0,
                  sense_rank: senseIndex + 1,
                  source: LEXIN_SOURCE,
                  source_node_type: 'B-lem',   // C-1218-32: the Lexin field the row comes from (a word row never comes from an idiom field)
                  confidence: 'high',
                  surface_form: lemEntries[0]?.text ?? lemma,
                  source_entry_id: entryIdForRow,
                  source_sub_id: e.sub_id ?? null,
                  entry_order: resolveEntryOrder(entryIdForRow),
                  ...entryMorph,
                });
              }
            });
          }

          // D10 27.10.2026 (agreed): a Ukr-def definition is ONE row with the
          // whole text (not split by "," ";" "|" like translations); Lexin
          // references ^word^ are kept as «word». See lexin-definition-text.ts.
          for (const e of entriesOfType(bucket, 'Ukr-def')) {
            if (!e.text?.trim()) continue;
            const entryIdForRow = e.id ?? entryId;
            const definitionText = cleanLexinDefinitionText(e.text);
            if (!definitionText) continue;

            translations.push({
              lexeme_id: lexemeId,
              expression_id: expressionId,
              language_code: 'uk',
              translation: definitionText,
              translation_type: 'definition',
              translation_rank: 0,
              sense_rank: 1,
              source: LEXIN_SOURCE,
              source_node_type: 'Ukr-def',   // C-1218-32: the Lexin field the row comes from (a word row never comes from an idiom field)
              confidence: 'medium',
              surface_form: null,
              source_entry_id: entryIdForRow,
              source_sub_id: e.sub_id ?? null,
              entry_order: resolveEntryOrder(entryIdForRow),
              ...entryMorph,
            });
          }

          for (const e of entriesOfType(bucket, 'E-def', 'N-def')) {
            if (!e.text?.trim()) continue;
            definitions.push({
              lexeme_id: lexemeId,
              expression_id: expressionId,
              language_code: 'nb',
              definition: e.text.trim(),
              source: LEXIN_SOURCE,
              source_type: e.type === 'N-def' ? 'n_def' : 'e_def',
              source_entry_id: e.id ?? entryId,
            });
          }

          for (const e of entriesOfType(bucket, 'B-def')) {
            if (!e.text?.trim()) continue;
            definitions.push({
              lexeme_id: lexemeId,
              expression_id: expressionId,
              language_code: 'en',
              definition: e.text.trim(),
              source: LEXIN_SOURCE,
              source_type: 'b_def',
              source_entry_id: e.id ?? entryId,
            });
          }

          const ukrEksEntries = entriesOfType(bucket, 'Ukr-eks');
          const eEksEntries = entriesOfType(bucket, 'E-eks', 'N-eks');
          for (const e of eEksEntries) {
            if (!linguisticText(e.text)) continue;
            const pair=pairLexinExample(e,eEksEntries,ukrEksEntries);
            examples.push({lexeme_id:lexemeId,expression_id:expressionId,language_code:'nb',
              example_text:e.text.trim(),translation_uk:pair.entry?.text.trim()??null,
              source:LEXIN_SOURCE,source_type:e.type==='N-eks'?'n_eks':'e_eks',source_entry_id:e.id??entryId,
              enrichment_evidence:lexinExampleEvidence({lexemeId,expressionId,lemma:normalizedLemma,
                pos:requestedPos,entryPos,url:lexin.url},e,pair)});
          }

          for (const e of entriesOfType(bucket, 'B-eks')) {
            if (!linguisticText(e.text)) continue;
            examples.push({
              lexeme_id: lexemeId,
              expression_id: expressionId,
              language_code: 'en',
              example_text: e.text.trim(),
              translation_uk: null,
              source: LEXIN_SOURCE,
              source_type: 'b_eks',
              source_entry_id: e.id ?? entryId,
            });
          }
        }
      }

      // ── Ветка E-idi: выражение найдено внутри статьи ──────────────────
      if (hasIdiMatch) {
        // C-1117-34 (agreed 18.11.2026): each expression of the entry with ITS translations (B-idi by sub_id right
        // after the expression, Ukr-idi by its place among the expressions). Before: index === index with both null
        // took the first B-idi of the entry («lyse opp» got «be conspicuous by one's absence»).
        for (const pair of pairLexinIdioms(bucket)) {
          const e = pair.idiom;
          if (!e.text?.trim()) continue;

          const parsed = parseIdiomText(e.text);
          if (!parsed.expressionVariants.some((v) => normalizeKey(v) === normalizedLemma)) continue;   // C-1218-31

          idiomMatches++;
          matchedEntryIds.push(entryId);

          const ukrIdi = pair.uk;
          const bIdi = pair.en;

          sourceEvidence.push({
            lexeme_id: lexemeId,
            expression_id: expressionId,
            source: LEXIN_SOURCE,
            source_status: 'e_idi',
            surface_form: e.text.trim(),
            expression_text: parsed.expressionText,
            hint_text: parsed.gloss,
            gloss_terms: parsed.glossTerms,
            ukr_translation: ukrIdi?.text?.trim() ?? null,
            evidence: {
              lexin_entry_id: e.id,
              lexin_sub_id: e.sub_id,
              type: e.type,
              raw_text: e.text,
              parsed,
              ukr_idi: ukrIdi ?? null,
              b_idi: bIdi ?? null,
              found_in_entry_id: entryId,
            },
            urls: [lexin.url],
          });

          if (ukrIdi?.text?.trim()) {
            const entryIdForRow = ukrIdi.id ?? entryId;
            translations.push({
              lexeme_id: expressionId ? null : lexemeId,
              expression_id: expressionId,
              language_code: 'uk',
              translation: cleanTranslationText(ukrIdi.text),
              translation_type: expressionId ? 'expression_primary' : 'primary',
              translation_rank: 0,
              sense_rank: 1,
              source: LEXIN_SOURCE,
              source_node_type: 'Ukr-idi',   // C-1218-32: the Lexin field the row comes from (a word row never comes from an idiom field)
              confidence: 'high',
              surface_form: ukrIdi.text.trim(),
              source_entry_id: entryIdForRow,
              source_sub_id: ukrIdi.sub_id ?? null,
              entry_order: resolveEntryOrder(entryIdForRow),
            });
          }

          if (bIdi?.text?.trim()) {
            const entryIdForRow = bIdi.id ?? entryId;
            translations.push({
              lexeme_id: expressionId ? null : lexemeId,
              expression_id: expressionId,
              language_code: 'en',
              translation: cleanTranslationText(bIdi.text),
              translation_type: expressionId ? 'expression_primary' : 'primary',
              translation_rank: 0,
              sense_rank: 1,
              source: LEXIN_SOURCE,
              source_node_type: 'B-idi',   // C-1218-32: the Lexin field the row comes from (a word row never comes from an idiom field)
              confidence: 'high',
              surface_form: bIdi.text.trim(),
              source_entry_id: entryIdForRow,
              source_sub_id: bIdi.sub_id ?? null,
              entry_order: resolveEntryOrder(entryIdForRow),
            });
          }

          for (const term of parsed.glossTerms) {
            glossCandidates.push({
              source_lexeme_id: lexemeId,
              source_expression_id: expressionId,
              gloss_term: normalizeKey(term),
              surface_gloss: parsed.gloss,
              surface_idi: e.text.trim(),
              uk_translation: null,
              translation_status: 'pending',
              target_lexeme_id: null,
              target_status: 'pending',
              promotion_status: 'pending',
              source: LEXIN_SOURCE,
              confidence: 'medium',
              evidence: {
                evidence_type: 'lexin_gloss_term',
                source_idi: e.text,
                gloss: parsed.gloss,
                all_gloss_terms: parsed.glossTerms,
              },
            });
          }
        }
      }
    }

    // Ранжирование и дедупликация ПО СМЫСЛУ (source_entry_id + sense_rank),
    // не по всей статье — переводы из разных статей/подсмыслов не
    // конкурируют за rank и не считаются дублями друг друга. ФИКС
    // (25.07.2026): добавлен sense_rank в ключ группировки — раньше все
    // "подсмыслы" внутри одной статьи (source_entry_id) делили один
    // rank-счётчик, из-за чего разные значения слова (см. cleanTranslation
    // SenseGroups выше) смешивались в общее ранжирование.
    // D10 07.11.2026 (agreed, D10_lexin_ru_fallback_v1, variant A): the
    // Ukrainian Lexin has NO entry of this headword (no headword match, no
    // expression match): the English (B-lem / B-idi) of the Russian Lexin is
    // written as an ordinary Lexin en translation. Same headword and POS rule
    // (and the homograph forms rule) as above; nothing else is taken from the
    // Russian response (no examples, no definitions). A dictionary en row
    // removes "≈" for en and AI no longer translates en for this card.
    let ruFallback: Record<string, unknown> = { used: false };
    if (!r9Allowed && lemMatches === 0 && idiomMatches === 0) {
      await loadRu();
      const ruRows = ruData ? englishFallback(lexinNodes(ruData), normalizedLemma, requestedPos,
        { cardForms: homographCardForms, allowUnknownPos }) : [];
      const ruOrder = extractEntryOrderFromResArray(ruData);
      for (const row of ruRows) {
        translations.push({
          lexeme_id: row.via === 'idi' && expressionId ? null : lexemeId,
          expression_id: expressionId,
          language_code: 'en',
          translation: row.translation,
          translation_type: expressionId ? 'expression_primary' : 'primary',
          translation_rank: 0,
          sense_rank: row.sense_rank,
          source: LEXIN_SOURCE,
          source_node_type: row.via === 'idi' ? 'B-idi' : 'B-lem',   // C-1218-32: the Lexin field the row comes from (a word row never comes from an idiom field)
          confidence: 'high',
          surface_form: row.surface_form,
          source_entry_id: row.source_entry_id,
          source_sub_id: row.source_sub_id,
          entry_order: ruOrder.has(row.source_entry_id) ? ruOrder.get(row.source_entry_id)! : fallbackOrderCounter++,
        });
      }
      ruFallback = { used: ruRows.length > 0, dictionary: LEXIN_RU_LANG, url: ruUrl, error: ruError,
        english_rows: ruRows.length, entry_ids: [...new Set(ruRows.map((r) => r.source_entry_id))] };
    }

    const seenPerEntry = new Map<string, Set<string>>();
    const rankPerEntry = new Map<string, number>();

    for (const t of translations) {
      if (t.translation_rank !== 0) continue;

      const entryKey = `${t.language_code}:${t.translation_type}:${t.source_entry_id ?? 'null'}:${t.sense_rank ?? 1}`;
      if (!seenPerEntry.has(entryKey)) {
        seenPerEntry.set(entryKey, new Set());
        rankPerEntry.set(entryKey, 0);
      }

      const dedupKey = (t.translation ?? '').toLowerCase().trim();
      const seen = seenPerEntry.get(entryKey)!;

      if (seen.has(dedupKey)) {
        t.translation_rank = -1;
        continue;
      }

      seen.add(dedupKey);
      const rank = (rankPerEntry.get(entryKey) ?? 0) + 1;
      rankPerEntry.set(entryKey, rank);
      t.translation_rank = rank;
    }

    let dedupedTranslations = translations
      .filter((t) => t.translation_rank !== -1)
      .map((t) => ({
        ...t,
        // C-1117-18: the entry's homograph / sense number (null = Lexin gives none)
        source_homograph: entryLabels.get(Number(t.source_entry_id))?.hom ?? null,
        source_polysemy: entryLabels.get(Number(t.source_entry_id))?.pol ?? null,
        // Every Lexin refresh establishes a new raw ordering. Clear derived
        // state so reorder and canonicalization run again on that ordering.
        // C-1216-18: unless the variants of the sense are the same as stored - see carryLexinOrder below.
        aspect_reorder_run: null,
        aspect_reorder_note: null,
        canonical_translation: null,
        canonicalization_metadata: null,
      }));

    if (dryRun) {
      return jsonResponse({
        ok: true,
        dry_run: true,
        lemma,
        lexeme_id: lexemeId,
        expression_id: expressionId,
        total_entries_in_response: entryBuckets.size,
        requested_pos: requestedPos,
        entries_matched: entriesMatched,
        entries_skipped_no_match: entriesSkippedNoMatch,
        entries_skipped_pos_mismatch: entriesSkippedPosMismatch,
        entries_skipped_unknown_pos: entriesSkippedUnknownPos,
        entries_skipped_homograph_forms: entriesSkippedHomographForms,
        homograph_card: homographCardForms !== null,
        entries_skipped_r9_shared: entriesSkippedR9,
        r9: r9Info,
        allow_unknown_pos: allowUnknownPos,
        pos_debug_entries: posDebugEntries,
        matched_entry_ids: [...new Set(matchedEntryIds)],
        lem_matches: lemMatches,
        idiom_matches: idiomMatches,
        matched_via_lem: lemMatches > 0,
        matched_via_idi: idiomMatches > 0,
        ru_fallback: ruFallback,
        would_upsert: {
          entity_translations: dedupedTranslations.length,
          expression_source_evidence: sourceEvidence.length,
          entity_definitions: definitions.length,
          entity_examples: examples.length,
          lexin_gloss_candidates: glossCandidates.length,
        },
        translations: dedupedTranslations,
        source_evidence: sourceEvidence,
        definitions,
        examples,
        gloss_candidates: glossCandidates,
      });
    }

    const {error:exampleSchemaError}=await supabase.from('entity_examples').select('enrichment_evidence').limit(0);
    if(exampleSchemaError) return jsonResponse({ok:false,error:'EXAMPLE_EVIDENCE_SCHEMA_REQUIRED',stage:'preflight'},500);

    // C-1216-18 (D113): the same variants of a sense keep their decided order and canonical text
    let keptOrderGroups = 0;
    if (dedupedTranslations.length) {
      let prevTr = supabase.from('entity_translations').select('lexeme_id,expression_id,language_code,translation_type,source_entry_id,sense_rank,translation,translation_rank,aspect_reorder_run,aspect_reorder_note,canonical_translation,canonicalization_metadata')
        .eq('source', LEXIN_SOURCE);
      prevTr = lexemeId ? prevTr.eq('lexeme_id', lexemeId) : prevTr.is('lexeme_id', null);
      prevTr = expressionId ? prevTr.eq('expression_id', expressionId) : prevTr.is('expression_id', null);
      const { data: prevTranslations, error: prevTrError } = await prevTr;
      // a failed read is not "no stored order": nothing of the card is overwritten (as C-1211-03)
      if (prevTrError) return jsonResponse({ ok: false, stage: 'load_previous_translation_order',
        error: 'SOURCE_CHECK_INCOMPLETE', detail: safeStringify(prevTrError) }, 503);
      const carriedOrder = carryLexinOrder(dedupedTranslations, (prevTranslations ?? []) as any[]);
      dedupedTranslations = carriedOrder.rows as typeof dedupedTranslations;
      keptOrderGroups = carriedOrder.kept;
    }

    // C-1123-47: the AI translation of an unchanged Lexin sentence is carried over (was erased by the rewrite and
    // translated again in every analysis); Lexin's own Ukrainian pair always wins
    let exampleRows = examples.filter((e) => linguisticText(e.example_text));
    let carriedAiTranslations = 0;
    let recheckAiTranslations = 0;
    // C-1127: also for translated rows (a Lexin pair keeps its card_sense_check while it is unchanged)
    if (exampleRows.some((e: any) => e.language_code === 'nb')) {
      let prev = supabase.from('entity_examples').select('language_code,example_text,translation_uk,enrichment_evidence')
        .eq('source', LEXIN_SOURCE).eq('language_code', 'nb').not('translation_uk', 'is', null);
      prev = lexemeId ? prev.eq('lexeme_id', lexemeId) : prev.is('lexeme_id', null);
      prev = expressionId ? prev.eq('expression_id', expressionId) : prev.is('expression_id', null);
      const { data: prevRows, error: prevError } = await prev;
      // C-1211-03: absence and a failed read are different. No card content may be
      // overwritten until its reusable translations have been read successfully.
      if (prevError) return jsonResponse({ ok: false, stage: 'load_previous_example_translations',
        error: 'SOURCE_CHECK_INCOMPLETE', detail: safeStringify(prevError) }, 503);
      const carried = carryLexinAiTranslations(exampleRows, (prevRows ?? []) as any[]);
      exampleRows = carried.rows as typeof exampleRows;
      carriedAiTranslations = carried.carried;
      recheckAiTranslations = carried.recheck;
    }

    // ── Write to DB ───────────────────────────────────────────────────
    const results: Record<string, { upserted: number; errors: string[] }> = {};

    async function upsertBatch(table: string, rows: any[], onConflict: string) {
      if (!rows.length) { results[table] = { upserted: 0, errors: [] }; return; }
      const errors: string[] = [];
      let upserted = 0;
      for (const row of rows) {
        const { error } = await supabase
          .from(table)
          .upsert({ ...row, updated_at: new Date().toISOString() }, { onConflict });
        if (error) errors.push(safeStringify(error));
        else upserted++;
      }
      results[table] = { upserted, errors };
    }

    await upsertBatch(
      'entity_translations',
      dedupedTranslations,
      'lexeme_id,expression_id,language_code,translation_type,source,source_entry_id,translation',
    );

    await upsertBatch(
      'expression_source_evidence',
      sourceEvidence,
      'lexeme_id,expression_id,source,source_status,expression_text',
    );

    await upsertBatch(
      'entity_definitions',
      definitions.filter((d) => d.definition?.trim()),
      'lexeme_id,expression_id,language_code,source,source_entry_id',
    );

    await upsertBatch(
      'entity_examples',
      exampleRows,
      'lexeme_id,expression_id,language_code,source,example_text',
    );
    if (results['entity_translations']) (results['entity_translations'] as any).kept_order_groups = keptOrderGroups;   // C-1216-18
    if (results['entity_examples']) Object.assign(results['entity_examples'] as any, { carried_ai_translations: carriedAiTranslations, recheck_ai_translations: recheckAiTranslations });

    await upsertBatch(
      'lexin_gloss_candidates',
      glossCandidates,
      'source_lexeme_id,source_expression_id,gloss_term,source',
    );

    // Удаляем устаревшие Lexin-строки, которые больше не проходят
    // текущие фильтры совпадения/POS. Иначе старые ошибки остаются в БД
    // навсегда после повторного прогона.
    async function cleanupStaleRows(
      table: string,
      currentRows: any[],
      selectColumns: string,
      keyOf: (row: any) => string,
    ) {
      if (Object.values(results).some((result) => result.errors.length > 0)) return;
      // C-1211-02: an entry held as ambiguous / insufficient keeps its rows - no cleanup of this card in this pass
      if (!r9CleanupAllowed) { (results[table] as any).cleanup_skipped = 'lexin_r9_entry_held'; return; }

      let query = supabase.from(table).select(`id,${selectColumns}`).eq('source', LEXIN_SOURCE);
      query = lexemeId ? query.eq('lexeme_id', lexemeId) : query.is('lexeme_id', null);
      query = expressionId ? query.eq('expression_id', expressionId) : query.is('expression_id', null);

      const { data: existing, error } = await query;
      if (error) {
        results[table].errors.push(`cleanup_lookup_failed: ${safeStringify(error)}`);
        return;
      }

      const validKeys = new Set(currentRows.map(keyOf));
      const staleIds = (existing ?? []).filter((row: any) => !validKeys.has(keyOf(row))).map((row: any) => row.id);
      if (!staleIds.length) return;

      const { error: deleteError } = await supabase.from(table).delete().in('id', staleIds);
      if (deleteError) results[table].errors.push(`cleanup_delete_failed: ${safeStringify(deleteError)}`);
      else (results[table] as any).deleted_stale = staleIds.length;
    }

    await cleanupStaleRows(
      'entity_translations',
      dedupedTranslations,
      'lexeme_id,expression_id,language_code,translation_type,source_entry_id,translation',
      (r) => [r.lexeme_id ?? '', r.expression_id ?? '', r.language_code ?? '', r.translation_type ?? '', r.source_entry_id ?? '', normalizeKey(r.translation ?? '')].join('|'),
    );
    await cleanupStaleRows(
      'entity_definitions',
      definitions.filter((d) => d.definition?.trim()),
      'lexeme_id,expression_id,language_code,source_entry_id,definition',
      (r) => [r.lexeme_id ?? '', r.expression_id ?? '', r.language_code ?? '', r.source_entry_id ?? '', normalizeKey(r.definition ?? '')].join('|'),
    );
    await cleanupStaleRows(
      'entity_examples',
      exampleRows,
      'lexeme_id,expression_id,language_code,example_text',
      (r) => [r.lexeme_id ?? '', r.expression_id ?? '', r.language_code ?? '', normalizeKey(r.example_text ?? '')].join('|'),
    );

    // C-1117-18: the card's main Lexin sense - the first entry in Lexin's order (resArray) with a Ukrainian translation;
    // pinned once, kept while that entry is still in Lexin's answer (otherwise re-pinned to the new first entry)
    let mainSense: unknown = null;
    if (!results['entity_translations']?.errors?.length && (lexemeId || expressionId)) {
      const ukRows = dedupedTranslations.filter((t: any) => t.language_code === 'uk' && t.source_entry_id != null)
        .sort((a: any, b: any) => (a.entry_order ?? 999999) - (b.entry_order ?? 999999));
      if (ukRows.length) {
        let first: any = ukRows[0];
        // which Lexin homograph the card is: decided only when the card's forms fit the entries of exactly one hom-N
        // (bok "book" / bok "beech"); otherwise undecided (null) and nothing is filtered on the card
        let decidedHom: number | null = null;
        const homs = [...new Set(ukRows.map((t: any) => t.source_homograph).filter((h: unknown) => h != null))] as number[];
        if (homs.length >= 2 && lexemeId && !expressionId) {
          let cardForms = homographCardForms;
          if (!cardForms) {
            const { data: formValues } = await lexinCardForms(supabase, lexemeId, freshSince);
            cardForms = cardFormWords((formValues as string[] | null) ?? []);
          }
          const fitting = homs.filter((h) => [...entryBuckets].some(([id, bucket]) =>
            entryLabels.get(Number(id))?.hom === h && ukRows.some((t: any) => Number(t.source_entry_id) === Number(id)) &&
            lexinEntryFitsCard(parseLexinMorphology(entriesOfType(bucket, 'E-mor', 'N-mor')
              .map((e) => String(e.text ?? '')).join(' ')), cardForms!)));
          if (fitting.length === 1) {
            decidedHom = fitting[0];
            first = ukRows.find((t: any) => t.source_homograph === decidedHom) ?? first;
          }
        }
        const { data: pinned, error: pinError } = await supabase.rpc('d10_card_main_sense_pin_v1', {
          p_lexeme_id: expressionId ? null : lexemeId, p_expression_id: expressionId ?? null, p_source: 'lexin',
          p_entry_id: String(first.source_entry_id), p_homograph: decidedHom,
          p_current_entry_ids: [...new Set(ukRows.map((t: any) => String(t.source_entry_id)))],
        });
        mainSense = pinError ? { error: pinError.message } : pinned;
      }
    }

    const totalErrors = Object.values(results).flatMap((r) => r.errors);

    return jsonResponse({
      ok: totalErrors.length === 0,
      dry_run: false,
      main_sense: mainSense,   // C-1117-18
      lemma,
      lexeme_id: lexemeId,
      expression_id: expressionId,
      total_entries_in_response: entryBuckets.size,
      requested_pos: requestedPos,
      entries_matched: entriesMatched,
      entries_skipped_no_match: entriesSkippedNoMatch,
      entries_skipped_pos_mismatch: entriesSkippedPosMismatch,
      entries_skipped_unknown_pos: entriesSkippedUnknownPos,
      allow_unknown_pos: allowUnknownPos,
      entries_skipped_r9_shared: entriesSkippedR9,
      r9: r9Info,
      matched_entry_ids: [...new Set(matchedEntryIds)],
      lem_matches: lemMatches,
      idiom_matches: idiomMatches,
      ru_fallback: ruFallback,
      results,
      errors: totalErrors.length > 0 ? totalErrors : undefined,
    });

  } catch (err) {
    return jsonResponse(
      { ok: false, stage: 'unhandled_exception', error: safeStringify(err), stack: err instanceof Error ? err.stack : null },
      500,
    );
  }
});
