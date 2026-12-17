import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
// C-1117-22: ranks of a group without ties
import { groupRanks, hasRankTies } from './ranks.ts';
// C-1206-06: complete reads
import { readAllIn } from '../_shared/paged-read.ts';
// C-1216-18: the version of the order decision, shared with the Lexin refresh that keeps it
import { REORDER_RUN_ID, fittingFirst } from '../_shared/lexin-order.ts';

const WORKER_NAME = 'translation-aspect-reorder-worker';
const RUN_ID = REORDER_RUN_ID;

// ФИКС (20.08.2026): было — ОДИН Gemini-вызов НА КАЖДУЮ multi-variant
// группу, последовательно (for-цикл, до ~200 групп за один запуск крона,
// каждые 2 минуты — см. cron.job). Найдено при разборе стоимости: 4132
// реальных AI-решений с 05.08 по 19.08 — на порядок больше, чем всё, что
// прошло через job-scoped ai-enrichment-worker за то же время (~1013).
// Это, вероятно, основной источник неожиданно высокого расхода (600 кр
// за период), не heal-путь job-completion-auditor (тот уже починен
// отдельно, но был на порядок меньше по объёму).
// Теперь: группы батчатся в ОДИН запрос к Gemini (до BATCH_SIZE групп за
// раз, тот же паттерн ref-сопоставления, что и в ai-enrichment-worker) —
// вместо до 200 отдельных вызовов на запуск крона, максимум
// ceil(200/BATCH_SIZE) ≈ 10 batch-вызовов.
const BATCH_SIZE = 20;

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

type RequestBody = {
  lexemeIds?: string[];      // job-scoped режим (как у authoritative V2 forms worker)
  expressionIds?: string[];
  batchSize?: number;        // global batch режим
  dryRun?: boolean;
};

type TranslationRow = {
  id: string;
  lexeme_id: string | null;
  expression_id: string | null;
  language_code: string;
  translation: string;
  translation_type: string;
  translation_rank: number;
  source_entry_id: string | null;
  sense_rank: number | null;
};

type GroupInfo = {
  key: string;
  group: TranslationRow[];
  lemma: string;
  pos: string | null;
  // C-1218-03: what the Lexin entry of the group says about its meaning (explanations nb / uk, examples)
  entry?: { explanation_nb: string[]; explanation_uk: string[]; examples_nb: string[] };
};

type BatchDecision = {
  ref: number;
  ordered_variants: string[];
  other_sense: string[];
  is_synonym_cluster: boolean;
  reasoning: string;
};

serve(async (req) => {
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const geminiKey = Deno.env.get('GEMINI_API_KEY');
  // ФИКС (25.07.2026): используем уже существующий в проекте GEMINI_API_KEY
  // вместо отдельного ANTHROPIC_API_KEY, которого в секретах проекта нет.
  // Имя модели — из отдельного секрета GEMINI_MODEL (уже используется где-то
  // ещё в пайплайне), с фолбэком на известную актуальную модель, если
  // секрет почему-то пуст.
  const geminiModel = Deno.env.get('GEMINI_MODEL') || 'gemini-2.0-flash';

  if (!supabaseUrl || !serviceRoleKey || !geminiKey) {
    return jsonResponse({ ok: false, error: 'Missing env vars' }, 500);
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey);
  const body = await safeJson<RequestBody>(req);
  const dryRun = body.dryRun ?? false;

  // ── Собрать группы: (entity, language_code, translation_type, source_entry_id)
  //    с count > 1 — только такие нуждаются в упорядочивании ────────────────
  let query = supabase
    .from('entity_translations')
    .select('id, lexeme_id, expression_id, language_code, translation, translation_type, translation_rank, source_entry_id, sense_rank')
    .in('language_code', ['uk', 'en'])
    .in('translation_type', ['primary', 'expression_primary'])
    .not('translation_rank', 'is', null)
    // C-1216-18 (D113): the order of AI rows is their main sense, approved by the review - never changed here
    .neq('source', 'ai_fallback')
    .is('aspect_reorder_run', null); // ещё не обработано этим воркером

  // C-1206-06: rows of the given cards / expressions read completely - one card can have dozens of Lexin variants
  // (brenne: 23), so 30 cards may pass 1000 rows; IDs in chunks, rows by key. The global sweep (no IDs) is unchanged.
  let rows: any[] | null;
  if (body.lexemeIds?.length || body.expressionIds?.length) {
    const column = body.lexemeIds?.length ? 'lexeme_id' : 'expression_id';
    const ids = (body.lexemeIds?.length ? body.lexemeIds : body.expressionIds) as string[];
    try {
      rows = await readAllIn(ids, (chunk, after, size) => {
        let q = supabase
          .from('entity_translations')
          .select('id, lexeme_id, expression_id, language_code, translation, translation_type, translation_rank, source_entry_id, sense_rank')
          .in('language_code', ['uk', 'en'])
          .in('translation_type', ['primary', 'expression_primary'])
          .not('translation_rank', 'is', null)
          .neq('source', 'ai_fallback')
          .is('aspect_reorder_run', null)
          .in(column, chunk).order('id').limit(size);
        if (after) q = q.gt('id', after);
        return q;
      }, (r: any) => r.id);
    } catch (e) {
      return jsonResponse({ ok: false, error: e instanceof Error ? e.message : String(e) }, 500);
    }
  } else {
    const { data, error } = await query.limit(body.batchSize ?? 200);
    if (error) return jsonResponse({ ok: false, error: error.message }, 500);
    rows = data;
  }
  if (!rows || rows.length === 0) {
    return jsonResponse({ ok: true, processed_groups: 0, message: 'No candidate rows' });
  }

  // Группировка по (entity_key, language_code, translation_type, source_entry_id, sense_rank)
  // ФИКС (25.07.2026, найдено на "bygge"): sense_rank добавлен в ключ —
  // без него разные значения слова в рамках одной статьи ("будувати" vs
  // "спертися/ґрунтуватися" для bygge) смешивались в одну группу, и AI
  // либо путал их порядок, либо отбрасывал часть слов, срабатывая на
  // защиту от галлюцинаций (набор слов до/после не совпадал).
  // C-1117-22 (agreed 17.11.2026): a group is always ranked WHOLE. The candidate rows (not yet processed) may be only a
  // part of their group (a batch cut, rows added later); ranking that part from 1 gave two rows the same rank in one
  // entry (trekke: "тягати" and "тягти" both rank 1, both canonical). So the complete group is loaded for every key.
  const groupKey = (row: TranslationRow) => [row.lexeme_id ?? row.expression_id ?? 'null', row.language_code,
    row.translation_type, row.source_entry_id ?? 'null', row.sense_rank ?? 1].join('|');
  const candidateKeys = new Set((rows as TranslationRow[]).map(groupKey));
  const fullRows = await loadCompleteGroups(supabase, rows as TranslationRow[]);
  const groups = new Map<string, TranslationRow[]>();
  for (const row of fullRows) {
    const key = groupKey(row);
    if (!candidateKeys.has(key)) continue;
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key)!.push(row);
  }

  // Только группы с >1 вариантом реально нуждаются в AI-решении
  const multiVariantGroups = [...groups.entries()].filter(([, g]) => g.length > 1);
  const singleVariantIds = [...groups.entries()]
    .filter(([, g]) => g.length === 1)
    .flatMap(([, g]) => g.map((r) => r.id));

  // Одиночные варианты — просто помечаем как обработанные, без AI-вызова
  if (!dryRun && singleVariantIds.length > 0) {
    await supabase
      .from('entity_translations')
      .update({ aspect_reorder_run: RUN_ID })
      .in('id', singleVariantIds);
  }

  let processed = 0;
  let reordered = 0;
  let leftAsIs = 0;
  let failed = 0;
  const results: any[] = [];

  // ФИКС (20.08.2026): подгружаем лемму/pos для ВСЕХ групп заранее, одним
  // батчем на lexeme_ids + одним на expression_ids — вместо getLemma()
  // по одному запросу на группу внутри цикла.
  const groupInfos: GroupInfo[] = [];

  if (multiVariantGroups.length > 0) {
    const lexemeIdsNeeded = [
      ...new Set(
        multiVariantGroups
          .map(([, g]) => g[0].lexeme_id)
          .filter((id): id is string => Boolean(id)),
      ),
    ];
    const expressionIdsNeeded = [
      ...new Set(
        multiVariantGroups
          .map(([, g]) => g[0].expression_id)
          .filter((id): id is string => Boolean(id)),
      ),
    ];

    const lemmaByLexemeId = new Map<string, { lemma: string; pos: string | null }>();
    const lemmaByExpressionId = new Map<string, { lemma: string; pos: string | null }>();

    if (lexemeIdsNeeded.length > 0) {
      const { data: lexemeRows } = await supabase
        .from('lexemes')
        .select('id, lemma, pos')
        .in('id', lexemeIdsNeeded);
      for (const l of lexemeRows ?? []) {
        lemmaByLexemeId.set(l.id, { lemma: l.lemma ?? '?', pos: l.pos ?? null });
      }
    }

    if (expressionIdsNeeded.length > 0) {
      const { data: expressionRows } = await supabase
        .from('expression_catalog')
        .select('id, lemma, pos')
        .in('id', expressionIdsNeeded);
      for (const e of expressionRows ?? []) {
        lemmaByExpressionId.set(e.id, { lemma: e.lemma ?? '?', pos: e.pos ?? null });
      }
    }

    for (const [key, group] of multiVariantGroups) {
      const lexemeId = group[0].lexeme_id;
      const expressionId = group[0].expression_id;
      const meta =
        (lexemeId ? lemmaByLexemeId.get(lexemeId) : null) ??
        (expressionId ? lemmaByExpressionId.get(expressionId) : null) ??
        { lemma: '?', pos: null };

      groupInfos.push({ key, group, lemma: meta.lemma, pos: meta.pos });
    }
    try { await attachEntryMeaning(supabase, groupInfos); }
    catch (e) { return jsonResponse({ ok: false, error: `entry meaning read failed (temporarily unavailable): ${safeErrorStringify(e)}` }, 500); }
  }

  // ФИКС (20.08.2026): группы отправляются в Gemini ПАЧКАМИ по BATCH_SIZE,
  // вместо одного вызова на группу. Один batch-вызов возвращает решения
  // для всех групп чанка разом, сопоставленные по "ref".
  for (let i = 0; i < groupInfos.length; i += BATCH_SIZE) {
    const chunk = groupInfos.slice(i, i + BATCH_SIZE);

    let decisions: Map<number, BatchDecision>;

    try {
      decisions = await callAiReorderBatch(geminiKey, geminiModel, chunk);
    } catch (e) {
      // Весь батч не удался — каждая группа этого чанка помечается failed,
      // остальные чанки продолжают обрабатываться.
      for (const info of chunk) {
        processed++;
        failed++;
        results.push({ key: info.key, lemma: info.lemma, action: 'failed', error: safeErrorStringify(e) });
      }
      continue;
    }

    for (let idx = 0; idx < chunk.length; idx++) {
      const info = chunk[idx];
      const decision = decisions.get(idx);
      processed++;

      if (!decision) {
        failed++;
        results.push({ key: info.key, lemma: info.lemma, action: 'failed', error: 'missing_in_batch_response' });
        continue;
      }

      const { key, group } = info;
      // C-1218-03: the variants of another meaning go last, whatever the group is
      const current = group.slice().sort((a, b) => a.translation_rank - b.translation_rank || a.id.localeCompare(b.id)).map((r) => r.translation);
      const base = decision.is_synonym_cluster ? current : decision.ordered_variants;
      const placed = info.entry?.explanation_nb.length ? fittingFirst(base, decision.other_sense) : base;
      if (placed !== base) decision.reasoning += ` [other meaning than the entry explains, placed last: ${decision.other_sense.join(', ')}]`;
      decision.ordered_variants = placed;
      if (decision.is_synonym_cluster && placed === base) {
        leftAsIs++;
        results.push({ key, lemma: info.lemma, action: 'left_as_is', reason: decision.reasoning });

        if (!dryRun) {
          // C-1117-22: the order stays, but two rows with the same rank get distinct ranks (old order, then id)
          const fixed = hasRankTies(group) ? groupRanks(group, []) : new Map<string, number>();
          const writeError = await writeGroup(supabase, group, fixed, 'synonym_cluster: ' + decision.reasoning);
          if (writeError) { leftAsIs--; failed++; results.pop(); results.push({ key, lemma: info.lemma, action: 'failed', error: writeError }); }

        }
        continue;
      }

      // C-1117-22: one rank per row, never two equal ranks in a group: the AI's order first; a variant the AI did not
      // return keeps its place AFTER the AI's list (old rank, then id) instead of keeping an old rank that may collide
      const newRanks = groupRanks(group, decision.ordered_variants);
      let anyChanged = false;

      for (const row of group) {
        const newRank = newRanks.get(row.id) ?? row.translation_rank;
        if (newRank !== row.translation_rank) anyChanged = true;
      }
      const writeError = dryRun ? null : await writeGroup(supabase, group, newRanks, decision.reasoning);
      if (writeError) {
        failed++;
        results.push({ key, lemma: info.lemma, action: 'failed', error: writeError });
        continue;
      }

      if (anyChanged) reordered++;
      results.push({
        key, lemma: info.lemma,
        action: dryRun ? 'dry_run_reorder' : 'reordered',
        before: group.sort((a, b) => a.translation_rank - b.translation_rank).map((r) => r.translation),
        after: decision.ordered_variants,
        reasoning: decision.reasoning,
      });

    }
  }

  return jsonResponse({
    ok: true, worker: WORKER_NAME, runId: RUN_ID, dryRun,
    processed_groups: processed, reordered, left_as_is: leftAsIs, failed,
    single_variant_marked: singleVariantIds.length,
    batch_calls_made: Math.ceil(groupInfos.length / BATCH_SIZE),
    results,
  });
});

// ФИКС (20.08.2026): переписано под ОДИН batch-вызов на несколько групп
// вместо одной группы за раз — тот же паттерн ref-сопоставления, что и в
// ai-enrichment-worker/callGeminiBatch. Каждая группа получает свой "ref"
// в промпте; модель обязана вернуть его же в ответе.
// C-1216-18: the ranks first, the mark of the whole group last and only when every rank is written: a failed write leaves the
// group open for the next attempt and is reported (before, the errors of these updates were not read). When a rank write
// fails, the ranks already changed go back - a half-written order would be a new main translation.
async function writeGroup(supabase: any, group: TranslationRow[], ranks: Map<string, number>, note: string): Promise<string | null> {
  const changed = group.filter((r) => ranks.has(r.id) && ranks.get(r.id) !== r.translation_rank);
  const done: TranslationRow[] = [];
  for (const row of changed) {
    const { error } = await supabase.from('entity_translations').update({ translation_rank: ranks.get(row.id) }).eq('id', row.id);
    if (error) {
      for (const d of done) await supabase.from('entity_translations').update({ translation_rank: d.translation_rank }).eq('id', d.id);
      return `rank_write_failed (temporarily unavailable): ${error.message}`;
    }
    done.push(row);
  }
  const { error } = await supabase.from('entity_translations').update({ aspect_reorder_run: RUN_ID, aspect_reorder_note: note })
    .in('id', group.map((r) => r.id));
  return error ? `mark_write_failed (temporarily unavailable): ${error.message}` : null;
}

// C-1117-22: all rows of the groups the candidates belong to (also the rows processed before), same filters
async function loadCompleteGroups(supabase: any, candidates: TranslationRow[]): Promise<TranslationRow[]> {
  const select = 'id, lexeme_id, expression_id, language_code, translation, translation_type, translation_rank, source_entry_id, sense_rank';
  const byId = new Map<string, TranslationRow>(candidates.map((r) => [r.id, r]));
  for (const column of ['lexeme_id', 'expression_id'] as const) {
    const ids = [...new Set(candidates.map((r) => r[column]).filter((id): id is string => Boolean(id)))];
    for (let i = 0; i < ids.length; i += 100) {
      const { data, error } = await supabase.from('entity_translations').select(select)
        .in(column, ids.slice(i, i + 100))
        .in('language_code', ['uk', 'en'])
        .in('translation_type', ['primary', 'expression_primary'])
        .not('translation_rank', 'is', null)
        .neq('source', 'ai_fallback')
        .limit(5000);
      if (error) throw new Error(`complete groups: ${error.message}`);
      for (const r of (data ?? []) as TranslationRow[]) {
        if (column === 'lexeme_id' && r.expression_id) continue;   // a word's rows only, not its expressions'
        byId.set(r.id, r);
      }
    }
  }
  return [...byId.values()];
}

// C-1218-03: the explanation and the sentences of the Lexin entry the variants come from
async function attachEntryMeaning(supabase: any, infos: GroupInfo[]): Promise<void> {
  for (const column of ['lexeme_id', 'expression_id'] as const) {
    const ids = [...new Set(infos.map((i) => i.group[0][column]).filter((x): x is string => Boolean(x)))];
    for (let i = 0; i < ids.length; i += 100) {
      const chunk = ids.slice(i, i + 100);
      const [defs, uk, ex] = await Promise.all([
        supabase.from('entity_definitions').select('lexeme_id, expression_id, source_entry_id, definition').in(column, chunk).eq('source', 'lexin').eq('language_code', 'nb').limit(1000),
        supabase.from('entity_translations').select('lexeme_id, expression_id, source_entry_id, translation').in(column, chunk).eq('source', 'lexin').eq('translation_type', 'definition').eq('language_code', 'uk').limit(1000),
        supabase.from('entity_examples').select('id, lexeme_id, expression_id, source_entry_id, example_text').in(column, chunk).eq('source', 'lexin').eq('language_code', 'nb').order('id').limit(1000),
      ]);
      for (const r of [defs, uk, ex]) if (r.error) throw new Error(r.error.message);
      for (const info of infos) {
        const g = info.group[0];
        if (!g[column]) continue;
        const of = (rows: any[], field: string, max: number) => (rows ?? []).filter((r) => r[column] === g[column] &&
          String(r.source_entry_id) === String(g.source_entry_id)).map((r) => String(r[field] ?? '').trim()).filter(Boolean).slice(0, max);
        info.entry = { explanation_nb: of(defs.data, 'definition', 3), explanation_uk: of(uk.data, 'translation', 3), examples_nb: of(ex.data, 'example_text', 6) };
      }
    }
  }
}

async function callAiReorderBatch(
  apiKey: string,
  model: string,
  infos: GroupInfo[],
): Promise<Map<number, BatchDecision>> {
  const items = infos.map((info, idx) => ({
    ref: idx,
    lemma: info.lemma,
    pos: info.pos,
    language_code: info.group[0].language_code,
    variants: info.group
      .slice()
      .sort((a, b) => a.translation_rank - b.translation_rank)
      .map((r) => r.translation),
    // which of the meanings of the explanation the group is (Lexin separates them by «;»)
    ...(info.entry?.explanation_nb.length ? { entry: info.entry, sense_no: info.group[0].sense_rank ?? 1 } : {}),
  }));

  const inputJson = JSON.stringify(items, null, 2);

  const prompt = `Нижче — масив груп варіантів перекладу різних норвезьких слів/виразів. Для КОЖНОЇ групи потрібно прийняти окреме рішення, незалежно від інших груп.

Кожен елемент масиву містить:
- "ref": числовий ідентифікатор групи (поверни той самий ref у відповіді)
- "lemma": норвезька лема
- "pos": частина мови (може бути null)
- "language_code": мова перекладу ("uk" — українська, "en" — англійська)
- "variants": варіанти перекладу цього слова зі словника, у довільному порядку

Для КОЖНОЇ групи: якщо варіанти є формами ОДНОГО дієслова/поняття, що відрізняються
видом (наприклад: базова недоконана форма "працювати" і похідна доконана форма
"попрацювати"), розстав їх так, щоб БАЗОВА (найбільш нейтральна, словникова, зазвичай
недоконана) форма йшла першою.

Якщо варіанти групи — це РІЗНІ синоніми або різні значення слова (не видова пара
одного кореня), НЕ переставляй їх — познач is_synonym_cluster=true для ЦІЄЇ групи і
залиш ordered_variants у вихідному порядку.

Якщо ОДИН з варіантів групи явно НЕ належить до видової пари інших (потрапив у цей
список помилково, наприклад інше значення слова), можеш його виключити з
ordered_variants ЦІЄЇ групи — головне, розглянь всі інші випадки що ЗАЛИШИЛИСЬ як
видову пару і розстав їх правильно.

ВАЖЛИВО (для кожної групи окремо): ordered_variants може містити МЕНШЕ слів, ніж у
вхідному списку variants цієї групи (якщо ти виключив явно невідповідні), але
НІКОЛИ не повинен містити слів, яких не було у variants цієї ж групи — НЕ вигадуй нові
слова і НЕ підставляй типовіший переклад замість наданих варіантів, і НЕ переноси
слова з ОДНІЄЇ групи в ІНШУ.

ЗНАЧЕННЯ (тільки для груп із полем "entry"): entry.explanation_nb — пояснення саме цієї статті словника, з якої взято варіанти
(кілька значень у ньому можуть бути розділені «;»), entry.explanation_uk — його переклад, entry.examples_nb — приклади статті.
Поверни у "other_sense" ті варіанти, які НЕ передають ЖОДНОГО значення з пояснення (називають іншу дію, предмет чи ознаку).
Синонім, вужче або рідше слово, інший вид чи стиль — НЕ інше значення. Не вирішуй, який варіант кращий або поширеніший.
Якщо сумніваєшся або поля "entry" немає — порожній масив.

Групи (масив JSON):
${inputJson}

Відповідай ЛИШЕ у форматі JSON-масиву, по одному об'єкту на кожну вхідну групу, без
жодного іншого тексту:
[
  {"ref": <той самий ref>, "ordered_variants": ["...", "..."], "is_synonym_cluster": false, "other_sense": [], "reasoning": "коротке пояснення"}
]`;

  const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${apiKey}`;

  const controller = new AbortController();
  // Батч из нескольких групп — таймаут увеличен относительно одиночного
  // вызова (было 20с на 1 группу), но не безгранично: WORKER_TIMEOUT в
  // job-enrichment-batch-worker для этой цепочки уже 35с (см. её вызов
  // enqueueTranslationReorderEnrichment), держим запас под тем потолком.
  const timeout = setTimeout(() => controller.abort(), 30000);

  let response: Response;
  try {
    response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify({
        contents: [{ parts: [{ text: prompt }] }],
        generationConfig: {
          temperature: 0,
          responseMimeType: 'application/json',
          // ФИКС (26.07.2026, найдено на "ta"): без явного maxOutputTokens
          // ответ для многозначных слов обрывался — нехватка лимита вывода.
          // Батч из нескольких групп пропорционально длиннее одной группы —
          // лимит поднят с 4096 до 8192.
          maxOutputTokens: 8192,
        },
      }),
      signal: controller.signal,
    });
  } catch (fetchError) {
    if (fetchError instanceof Error && fetchError.name === 'AbortError') {
      throw new Error('Gemini API request timeout — aborted after 30000ms');
    }
    throw fetchError;
  } finally {
    clearTimeout(timeout);
  }

  if (!response.ok) {
    throw new Error(`Gemini API ${response.status}: ${await response.text()}`);
  }

  const data = await response.json();
  const text = data?.candidates?.[0]?.content?.parts?.[0]?.text ?? '';
  const cleaned = text.replace(/```json|```/g, '').trim();

  if (!cleaned) {
    throw new Error(`Gemini API returned empty text. Full response: ${JSON.stringify(data).slice(0, 500)}`);
  }

  const extractedJson = extractFirstJsonArray(cleaned);

  if (!extractedJson) {
    throw new Error(
      `Gemini API response temporarily incomplete (no closed JSON array found): ${cleaned.slice(0, 300)}`,
    );
  }

  let parsed: any;
  try {
    parsed = JSON.parse(extractedJson);
  } catch (parseError) {
    throw new Error(
      `Gemini API returned malformed/temporarily unparseable JSON: ${safeErrorStringify(parseError)}. Raw (truncated): ${cleaned.slice(0, 300)}`,
    );
  }

  if (!Array.isArray(parsed)) {
    throw new Error('AI batch response is not a JSON array');
  }

  const byRef = new Map<number, BatchDecision>();

  for (const entry of parsed) {
    if (!entry || typeof entry.ref !== 'number') continue;
    if (!Array.isArray(entry.ordered_variants)) continue;

    const info = infos[entry.ref];
    if (!info) continue; // неизвестный ref — игнорируем, не роняем весь батч

    // ФИКС (25.07.2026, v2 — та же логика anti-hallucination, что и в
    // одиночной версии, применена per-группа): запрещено ДОБАВЛЯТЬ слова,
    // которых не было во входе ЭТОЙ группы (output ⊄ input). Слова, которые
    // AI законно исключил, дописываются в конец в исходном порядке.
    function stripParenthetical(v: string): string {
      return v.replace(/\s*\([^)]*\)\s*/g, ' ').replace(/\s+/g, ' ').trim();
    }

    function isPresentInInput(outputWord: string): boolean {
      const normalizedOutput = normalizeReorderText(outputWord);
      return info.group.some((row) => {
        const inputVariant = row.translation;
        const normalizedInput = normalizeReorderText(inputVariant);
        if (normalizedInput === normalizedOutput) return true;
        const strippedInput = normalizeReorderText(stripParenthetical(inputVariant));
        return strippedInput === normalizedOutput || strippedInput.includes(normalizedOutput) || normalizedOutput.includes(strippedInput);
      });
    }

    const outputWords: string[] = entry.ordered_variants.map((v: string) => String(v));
    const outputSet = new Set(outputWords.map(normalizeReorderText));
    const inventedWords = outputWords.filter((v) => !isPresentInInput(v));

    if (inventedWords.length > 0) {
      // Эта конкретная группа отбрасывается как failed — не роняет весь батч.
      continue;
    }

    const inputVariants = info.group.map((r) => r.translation);
    const droppedWords = inputVariants.filter((v) => !outputSet.has(normalizeReorderText(v)));
    const finalOrderedVariants = [...outputWords, ...droppedWords];

    byRef.set(entry.ref, {
      ref: entry.ref,
      ordered_variants: finalOrderedVariants,
      other_sense: (Array.isArray(entry.other_sense) ? entry.other_sense : []).map(String).filter((v: string) => inputVariants.some((x) => normalizeReorderText(x) === normalizeReorderText(v))),
      is_synonym_cluster: Boolean(entry.is_synonym_cluster),
      reasoning: String(entry.reasoning ?? '') + (droppedWords.length > 0
        ? ` [Примітка: AI виключив зі зіставлення видової пари: ${droppedWords.join(', ')} — залишено в кінці списку без зміни.]`
        : ''),
    });
  }

  return byRef;
}

// Аналог extractFirstJsonObject из одиночной версии, но для МАССИВА
// верхнего уровня (Gemini иногда добавляет текст после JSON — тот же
// класс проблемы, что и в одиночной версии, см. её комментарии).
function extractFirstJsonArray(text: string): string | null {
  const start = text.indexOf('[');
  if (start === -1) return null;

  let depth = 0;
  let inString = false;
  let escaped = false;

  for (let i = start; i < text.length; i++) {
    const ch = text[i];

    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch === '\\') {
        escaped = true;
      } else if (ch === '"') {
        inString = false;
      }
      continue;
    }

    if (ch === '"') {
      inString = true;
    } else if (ch === '[') {
      depth++;
    } else if (ch === ']') {
      depth--;
      if (depth === 0) {
        return text.slice(start, i + 1);
      }
    }
  }

  return null; // не закрылась ни одна скобка до конца текста — обрезано
}

function normalizeReorderText(v: string): string {
  return v.toLowerCase().trim();
}

function normalizeText(v: string): string {
  return v.toLowerCase().trim();
}

function safeErrorStringify(e: unknown): string {
  if (e instanceof Error) return e.message;
  try { return JSON.stringify(e); } catch { return String(e); }
}

async function safeJson<T>(req: Request): Promise<T> {
  try { return await req.json(); } catch { return {} as T; }
}

function jsonResponse(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload, null, 2), {
    status, headers: { ...corsHeaders, 'Content-Type': 'application/json; charset=utf-8' },
  });
}
