import { aiReviewOutcome, boundedErrorText, enrichmentFailure, withoutGenerationRequests } from '../_shared/ai-review-outcome.ts';
import { sourceFetch, sourceHandler, throwIfSourceDeferred, onSourceDeferred, isSourceDeferred } from '../_shared/source-request.ts';
import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {isResidueRetryable,residueRetryDelaySeconds} from '../_shared/d10-enrichment-residue-policy.ts';
// C-1207-10: waiting for a review continuation is not a failed attempt
import {continuationWaitOf,CONTINUATION_WAIT_LIMIT} from '../_shared/d10-enrichment-residue-policy.ts';
import { rateLimitRetrySeconds } from '../_shared/d10-rate-limit.ts';
import {aggregateItemOutcome,enrichmentWorkerPageLimit,selectAggregateBatch} from '../_shared/d10-enrichment-page-contract.ts';
import { ENRICHMENT_REVIEW_PATTERN } from '../_shared/d10-review-decisions.ts';
// C-1123-30: a grey card whose part of speech the fresh check did not confirm is not sent to the AI translation
import { isPosUnconfirmedItem, POS_UNCONFIRMED_SKIPPED } from '../_shared/d10-pos-unconfirmed.ts';
import { SAME_CARD_OTHER_ITEM, splitSameCardItems } from '../_shared/d10-same-card-items.ts';
// C-1206-06: complete reads of a big job
import { readAllByKey } from '../_shared/paged-read.ts';

// ============================================================================
// job-enrichment-batch-worker (v3)
//
// ФИКС v2 (два критичных бага в v1):
//
// 1. НЕТ ТАЙМАУТА на внешние fetch-вызовы вообще. Если один item завис
//    (NAOB/Ordbokene/Lexin/Gemini не отвечают), весь for-цикл висит
//    бесконечно — пока внешний таймаут pipeline-supervisor (45с) не оборвёт
//    соединение СНАРУЖИ. При этом сам fetch внутри этой функции продолжает
//    висеть на сервере (не отменяется автоматически обрывом вызывающей
//    стороны), а на следующий тик всё повторяется на том же offset —
//    диагностировано по last_error: "The signal has been aborted" в
//    pipeline_supervisor_state, застрявшем на одном и том же offset много
//    тиков подряд. Добавлен AbortController с таймаутом 20с на каждый
//    внешний вызов — заметно короче внешнего таймаута supervisor'а (45с),
//    чтобы этот воркер ГАРАНТИРОВАННО успевал вернуть структурированный
//    ответ (успех или классифицированная ошибка) до того, как supervisor
//    оборвёт свой вызов по таймауту.
//
// 2. Возвращались только {processed, has_more, next_offset, total} — БЕЗ
//    failed/retryable/permanent. pipeline-supervisor's classifyWorkerResult
//    явно проверяет result.data.failed/retryable/permanent — без этих
//    полей частичные сбои (отдельные items не прошли, но не таймаут)
//    были НЕВИДИМЫ supervisor'у: он видел просто ok:true и шёл дальше,
//    молча теряя данные. Теперь каждая цепочка возвращает эти поля.
//
// Заодно: последовательный for...await заменён на чанкованный параллелизм
// (по 3 одновременно) — то же ускорение, что и раньше обсуждали, без
// возврата к риску слишком резкого всплеска соединений (не 8-20 разом,
// а маленькими группами).
//
// ФИКС (forms integration): добавлена цепочка 'forms' —
// enqueueFormsEnrichment вызывает authoritative V2 worker в job-scoped
// режиме (передаёт конкретные lexeme_id текущего job'а через body.lexemeIds),
// а не глобальный batch по алфавиту. См. VALID_CHAINS и switch ниже.
//
// ФИКС (naob_synonyms integration): добавлена цепочка 'naob_synonyms',
// размещённая в round-robin СРАЗУ ПОСЛЕ 'naob'. Round-robin проходит
// каждую цепочку полностью (до has_more=false) прежде чем перейти к
// следующей, поэтому к моменту старта 'naob_synonyms' кэш
// naob_article_cache уже гарантированно заполнен статьями для всех
// expression'ов этого job'а — их туда кладёт предыдущая, 'naob'-цепочка.
// 'naob_synonyms' не ходит на сайт NAOB заново: она подбирает slug тем же
// способом, что и naob-pipeline-worker (buildCandidateSlugs), ищет
// совпадение в уже тёплом кэше и вызывает naob-synonym-extractor с
// dry_run:false. Прямой связи lexeme/expression → naob_slug в схеме нет,
// поэтому slug каждый раз перевычисляется из леммы, а не читается из
// колонки.
//
// ФИКС (translation canonicalization integration):
// добавлена отдельная job-scoped цепочка 'translation_canonicalization'
// после authoritative_ai_fallback и перед forms.
//
// Цепочка:
//   1) собирает lexeme_id token-items текущей страницы job;
//   2) вызывает translation-canonicalization-worker одним batch-запросом;
//   3) итоговые значения остаются в entity_translations. Клиент читает их
//      через единый read RPC; копирование в колонки lexemes удалено.
//
// ФИКС (lexeme_translation integration, 11.07.2026):
// authoritative-enrichment-pipeline-worker (цепочка 'authoritative') делает
// promoteExpressionIfVerified только для item_type === 'expression' — для
// item_type === 'lexeme' (обычные однословные лексемы, match_type='token')
// он собирает verification evidence (Ordbokene/NAOB "есть ли слово в
// словаре"), но НИКОГДА не пишет entity_translations. lexin-enrichment-worker
// (парсинг Lexin, извлечение реальных переводов) вызывался автоматически
// ТОЛЬКО из enqueueExpressionTranslationEnrichment — то есть только для
// match_type='expression'. Для обычных слов Lexin-переводы никогда не
// подтягивались автоматически; 'translation_canonicalization' (которая
// рассчитывает на уже существующие Lexin primary-переводы) для обычных слов
// канонизировать было нечего, кроме случайных ai_fallback-записей.
//
// Добавлена цепочка 'lexeme_translation' — зеркало
// enqueueExpressionTranslationEnrichment, но для лексем. В
// pipeline-supervisor размещена ДО 'authoritative', чтобы Lexin-переводы
// были готовы до authoritative_ai_fallback (иначе AI может решить, что
// перевод "отсутствует", и сгенерировать fallback раньше, чем настоящий
// Lexin-перевод вообще появится) и до translation_canonicalization.
//
// Lexin повторно в 'translation_canonicalization' здесь НЕ вызывается: к
// этому моменту 'lexeme_translation'/'expression_translation' уже
// завершены, а authoritative_ai_fallback уже закрыл недостающие данные.
//
// ФИКС (translation_reorder integration, 25.07.2026): добавлена цепочка
// 'translation_reorder' МЕЖДУ 'authoritative_ai_fallback' и
// 'translation_canonicalization'. Найдено на живых данных (arbeide):
// Lexin отдаёт варианты перевода одного смысла (напр. "працювати"/
// "попрацювати" — видова пара одного дієслова) в произвольном порядке,
// не по лингвистической базовости — сайт lexin.oslomet.no показывает
// "працювати" как основний варіант, а наш парсер молча брав перший по
// порядку появления в JSON-відповіді ("попрацювати"). Это влияло на
// выбор основного перевода в read-модели entity_translations, потому что
// она учитывает translation_rank. 'translation_reorder' вызывает
// translation-aspect-reorder-worker (Gemini), который переставляет
// translation_rank внутри каждой multi-variant группы так, чтобы базова
// форма шла первой — с защитой от AI-галлюцинаций (проверка, что набор
// слов до/после совпадает). Обязательно ДО 'translation_canonicalization'
// — иначе canonicalization/sync зафиксирует ещё неправильный порядок.
//
// ФИКС (20.08.2026, найдено при разборе стоимости): 'translation_reorder'
// была полностью реализована (enqueueTranslationReorderEnrichment), но
// НИКОГДА не была добавлена ни в VALID_CHAINS, ни в switch ниже — то есть
// физически недостижима через этот воркер вообще. Единственный путь, каким
// эта логика реально работала — отдельный ГЛОБАЛЬНЫЙ pg_cron (каждые 2
// минуты, по всей базе, независимо от job'ов), который звал
// translation-aspect-reorder-worker напрямую в global-batch режиме. Тот
// путь к тому же вызывал Gemini ОТДЕЛЬНО на каждую multi-variant группу
// (без батчинга) — измерено 4132 реальных AI-решения за 05.08-19.08,
// на порядок больше всего остального вместе взятого, вероятная главная
// статья расхода. Теперь: (1) 'translation_reorder' добавлена в
// VALID_CHAINS и switch — цепочка наконец достижима через обычный job-
// scoped пайплайн; (2) enqueueTranslationReorderEnrichment переписана —
// НЕ постранично (offset/limit больше не используются для пагинации
// здесь), а забирает ВСЕ lexeme_id job'а разом за один шаг (has_more
// всегда false) — к моменту, когда pipeline-supervisor доходит до этой
// цепочки (после authoritative_ai_fallback), все переводы job'а уже
// записаны, нет смысла растягивать на несколько тиков; сам
// translation-aspect-reorder-worker (см. его отдельный файл, v2) уже
// эффективно батчит группы по 20 в один Gemini-вызов внутри. Отдельный
// глобальный cron (id=3 в cron.job) предлагается отключить —
// см. `SELECT cron.unschedule(3)` — раз job-scoped путь покрывает все
// новые переводы сам.
//
// ФИКС (20.08.2026, второй): next_offset у 'translation_reorder' был
// null — из-за этого pipeline-supervisor записывал
// enrichment_offsets['translation_reorder'] как 0 даже после полной
// обработки всего job'а (Number(null) ?? offset → 0 || offset → offset,
// см. processOneStep в pipeline-supervisor), и done_count в
// get_job_chain_progress навсегда показывал 0 для этой цепочки, хотя
// is_complete корректно становился true (по первому условию —
// chain_index уже сдвинулся дальше). Теперь next_offset = rawItems.length
// — done_count отображается верно, has_more по-прежнему всегда false.
//
// ФИКС (24.08.2026, найдено на живых данных: job e785ccf2, "brenne"):
// isRetryable() не распознавал "missing_in_batch_response" (тот самый
// редкий, но ожидаемый случай, когда translation-aspect-reorder-worker's
// batch-режим не находит ref для одной группы в ответе Gemini — см. её
// собственный файл, v2) — классифицировался как permanent, из-за чего
// ОДНА пропущенная группа из 30 (99% успеха) блокировала ВЕСЬ job в
// needs_manual_review. Теперь retryable — следующий тик просто повторит
// попытку для job'а целиком, что почти наверняка пройдёт (Gemini редко
// повторяет один и тот же пропуск дважды подряд).
// ============================================================================

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;

const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const DEFAULT_BATCH_LIMIT = 3;
const MAX_BATCH_LIMIT = 8;
const CONCURRENCY = 3;

// ФИКС: было отсутствует. Должен быть заметно короче внешнего таймаута
// pipeline-supervisor (45000мс) на вызов ЭТОЙ функции целиком — иначе
// гонка таймаутов (см. шапку файла).
const WORKER_TIMEOUT_MS = 20000;
// This pipeline calls several internal workers sequentially. The observed
// complete få/18820 run took 29.2 s; keep below supervisor's 45 s budget.
const ORDBOKENE_PIPELINE_TIMEOUT_MS = 36000;
// D10 12.11.2026 (tempo 3b): one call carries a whole naob page (up to 6
// expressions, 3 at a time inside); stays under the supervisor's 45 s.
const NAOB_BATCH_TIMEOUT_MS = 40000;
// D10 12.11.2026 (agreed, tempo): expression AI page (up to 15, see
// enrichmentWorkerPageLimit) = parallel calls of 5. Was 8: a call of 8 stood at
// the 40 s limit (ta 37 s max; gå 391a22d6: timeouts "signal has been aborted"
// -> batch split 8 -> 4). 5 per call = ~18-20 s.
// C-1123-11 (agreed 23.11.2026, query 663, job kjenne 8247449e): calls of 5 expressions took over 40 s (generation +
// review + the in-call retry of a rejected example) -> "signal has been aborted", the whole call (also the expressions
// already done) went to retry, 10 minutes of retries with a pause each. 3 per call stays inside 40 s; the parts still
// run in parallel, so the page (10) costs about the same time.
const AI_EXPRESSION_CALL_SIZE = 3;
// C-1201-05: caller timeout of one ai-enrichment-worker call for words (expressions use 40 s as well)
const AI_WORD_CALL_TIMEOUT_MS = 40000;

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body, null, 2), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json; charset=utf-8' },
  });
}

function safeStringify(value: unknown): string {
  try {
    if (value instanceof Error) return value.message;
    if (typeof value === 'string') return value;
    return JSON.stringify(value, null, 2);
  } catch { throwIfSourceDeferred();
    return String(value);
  }
}

type WorkerResult = { ok: boolean; status: number; data: any };

async function callWorkerJson(
  workerName: string,
  payload: Record<string, unknown>,
  timeoutMs = WORKER_TIMEOUT_MS,
): Promise<WorkerResult> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);

  try {
    const response = await sourceFetch(`${SUPABASE_URL}/functions/v1/${workerName}`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
      signal: controller.signal,
    });

    const text = await response.text().catch(() => '');

    let data: any;
    try {
      data = JSON.parse(text);
    } catch { throwIfSourceDeferred();
      data = { raw: text };
    }

    const retryAfterHeader = response.headers.get('retry-after');
    if (retryAfterHeader && data && typeof data === 'object') {
      const seconds = Number(retryAfterHeader);
      const parsed = Number.isFinite(seconds)
        ? Math.ceil(seconds)
        : Math.ceil((Date.parse(retryAfterHeader) - Date.now()) / 1000);
      if (Number.isFinite(parsed) && parsed > 0) data.retry_after_seconds = parsed;
    }
    return { ok: response.ok && data?.ok !== false, status: response.status, data };
  } catch (err) { throwIfSourceDeferred();
    // D10 12.11.2026 (tempo 1): the platform limit on function -> function
    // calls is a wait with a known length, not a timeout.
    const rateLimitSeconds = rateLimitRetrySeconds(err);
    if (rateLimitSeconds) {
      return {
        ok: false,
        status: 429,
        data: { error: safeStringify(err), rate_limited: true,
          retry_after_seconds: rateLimitSeconds, worker: workerName },
      };
    }
    return {
      ok: false,
      status: 0,
      data: { error: safeStringify(err), timeout: true, worker: workerName },
    };
  } finally {
    clearTimeout(timer);
  }
}

function isRetryable(status: number, data: any): boolean {
  return isResidueRetryable(status,data);
  /* Legacy explanation retained below for source history.
  const text = JSON.stringify(data ?? '').toLowerCase();
  return (
    status === 0 ||
    status === 429 ||
    (status >= 500 && status <= 599) ||
    // ФИКС: Cloudflare 520 ("Web server is returning an unknown error") и
    // похожие нестандартные 5xx приходят не как HTTP-статус самого вызова
    // (тот часто 200 — воркер сам успешно ответил телом {ok:false,...}),
    // а ВЛОЖЕННО, внутри data.errors[].data.steps.<step>.status. Точный
    // список кодов выше эту вложенность не видит. Регексп ловит любой
    // "status": 5xx где угодно в теле ответа, включая вложенные шаги
    // article_fetch/similar в ordbokene-lexeme-pipeline-worker и т.п.
    /"status"\s*:\s*5\d\d/.test(text) ||
    text.includes('timeout') ||
    text.includes('temporarily') ||
    text.includes('unavailable') ||
    text.includes('high demand') ||
    text.includes('wallclocktime') ||
    text.includes('worker_resource_limit') ||
    // ДОБАВЛЕНО (07.08.2026): Gemini billing/quota-ошибки — найдено на
    // живых данных ("prepayment credits are depleted", HTTP 429 внутри
    // тела ответа от вложенного вызова к Gemini, не как статус самого
    // вызова к этой функции — буквальная проверка status===429 на
    // ВНЕШНЕМ HTTP-статусе этого сбоя не ловила, потому что сам вызов к
    // job-enrichment-batch-worker возвращал 200, а 429 был спрятан
    // внутри вложенного errors[].error текста). RESOURCE_EXHAUSTED бывает
    // и временным (rate limit — само пройдёт на следующем тике), и
    // постоянным (кредиты кончились — нужно вручную пополнить баланс) —
    // но в ОБОИХ случаях правильнее дать supervisor'у повторить попытку
    // на следующих тиках, а не сразу блокировать весь job в
    // needs_manual_review. Если баланс реально исчерпан навсегда — job
    // будет просто ждать на retry, пока пользователь не пополнит, что
    // лучше, чем ошибочно считать это permanent и требовать полного
    // перезапуска job'а вручную.
    text.includes('resource_exhausted') ||
    text.includes('quota') ||
    // ФИКС (24.08.2026): см. комментарий в шапке файла — редкий, ожидаемый
    // пропуск одной группы в batch-ответе Gemini у translation-aspect-
    // reorder-worker не должен блокировать весь job.
    text.includes('missing_in_batch_response') ||
    /"code"\s*:\s*429/.test(text)
  ); */
}

function retryDelaySeconds(result: WorkerResult): number {
  return residueRetryDelaySeconds(result);
}

type ChainResult = {
  processed: number;
  successful: number;
  failed: number;
  retryable: number;
  permanent: number;
  has_more: boolean;
  next_offset: number | null;
  total: number | null;
  errors?: Record<string, unknown>[];
  residue_waiting?: number;
  residue_failed?: number;
  forms_v2?: {
    persisted: boolean;
    persisted_count: number;
    failed_lexeme_ids: string[];
    status: number;
    processed: number;
    failed: number;
    error?: string;
  };
  compound_v1?: Record<string, unknown>;
  family_rebind_v1?: Record<string, unknown>;
};

const EMPTY_RESULT: ChainResult = {
  processed: 0,
  successful: 0,
  failed: 0,
  retryable: 0,
  permanent: 0,
  has_more: false,
  next_offset: null,
  total: 0,
};

function registerSourceClaimCleanup(jobId:string,chain:Chain,claims:any[]) {
  onSourceDeferred(async error=>{
    if(!claims.length)return;
    const {error:releaseError}=await supabase.rpc('d10_release_enrichment_budget_v1',{
      p_job_id:jobId,p_chain:chain,p_claims:claims,
      p_retry_at:error.retryAt,p_reason:error.reason,
    });
    if(releaseError)throw new Error('ENRICHMENT_SOURCE_RELEASE_FAILED:'+safeStringify(releaseError));
  });
}

async function runChunked<T>(
  items: T[],
  concurrency: number,
  processor: (item: T) => Promise<WorkerResult>,
  tracking?: { jobId: string; chain: Chain; itemId: (item: T) => string | null },
): Promise<{ successful: number; failed: number; retryable: number; permanent: number; errors: Record<string, unknown>[]; residueWaiting: number; residueFailed: number }> {
  let successful = 0;
  let failed = 0;
  let retryable = 0;
  let permanent = 0;
  const errors: Record<string, unknown>[] = [];

  let selected = items;
  if (tracking) {
    const candidates = items.map((item) => tracking.itemId(item)).filter((id): id is string => Boolean(id));
    const { data, error } = await supabase.rpc('d10_claim_enrichment_budget_v1', {
      p_job_id: tracking.jobId, p_chain: tracking.chain,
      p_item_ids: candidates, p_stale_seconds: 180,
    });
    if (error) throw new Error(`ENRICHMENT_RESIDUE_CLAIM_FAILED:${safeStringify(error)}`);
    registerSourceClaimCleanup(tracking!.jobId,tracking!.chain,data??[]);
    const claimed = new Set((data ?? []).map((row: any) => String(row.item_id)));
    selected = items.filter((item) => {
      const id = tracking.itemId(item);
      return id ? claimed.has(id) : false;
    });
  }

  async function persist(item: T, status: 'done'|'no_data'|'retry'|'failed', code: string, detail?: unknown, retryAfter?: number) {
    if (!tracking) return;
    const id = tracking.itemId(item);
    if (!id) return;
    const retryDelay = status === 'retry' ? retryAfter ?? 30 : null;
    const { error } = await supabase.rpc('d10_record_enrichment_outcome_v1', {
      p_job_id: tracking.jobId, p_chain: tracking.chain, p_item_id: id,
      p_status: status, p_outcome_code: code,
      // C-1206-07: a cut error text says so; the generation request goes to the evidence, not into the text
      p_error: detail == null ? null : boundedErrorText(safeStringify(withoutGenerationRequests(detail))),
      p_evidence: aiReviewOutcome(detail), p_retry_after_seconds: retryDelay,
    });
    if (error) throw new Error(`ENRICHMENT_OUTCOME_WRITE_FAILED:${safeStringify(error)}`);
  }

  for (let i = 0; i < selected.length; i += concurrency) {
    const chunk = selected.slice(i, i + concurrency);
    const settled = await Promise.allSettled(chunk.map((item) => processor(item)));

    for (let j = 0; j < settled.length; j++) {
      const outcome = settled[j];

      if (outcome.status === 'rejected') {
        if (isSourceDeferred(outcome.reason)) continue;
        failed++;
        retryable++;
        await persist(chunk[j], 'retry', 'worker_rejected', outcome.reason);
        errors.push({ item: chunk[j], retryable: true, error: safeStringify(outcome.reason) });
        continue;
      }

      const result = outcome.value;

      if (result.ok) {
        successful++;
        const body = JSON.stringify(result.data ?? '').toLowerCase();
        const noData = (result.data?.skipped === true &&
          (body.includes('no result') || body.includes('not found') || body.includes('nothing to'))) ||
          body.includes('no_source_article');
        // C-1207-05: a worker answer "skipped" with its reason keeps that reason in the journal (was: worker_completed)
        const skipReason = result.data?.skipped === true && typeof result.data?.reason === 'string'
          ? String(result.data.reason).replace(/[^a-z0-9_]+/gi, '_').slice(0, 60) : null;
        await persist(chunk[j], noData ? 'no_data' : 'done',
          noData ? 'source_no_data' : skipReason ? `skipped_${skipReason}` : 'worker_completed', result.data);
        continue;
      }

      failed++;
      const retry = isRetryable(result.status, result.data);
      if (retry) retryable++;
      else permanent++;

      await persist(chunk[j], retry ? 'retry' : 'failed',
        retry ? 'retryable_worker_error' : 'permanent_worker_error', result.data,
        retryDelaySeconds(result));

      errors.push({ item: chunk[j], retryable: retry, status: result.status, data: result.data });
    }
    throwIfSourceDeferred();
  }

  let residueWaiting = 0;
  let residueFailed = 0;
  if (tracking) {
    const ids = items.map((item) => tracking.itemId(item)).filter((id): id is string => Boolean(id));
    const { data, error } = await supabase.rpc('d10_enrichment_residue_summary_v1', {
      p_job_id: tracking.jobId, p_chain: tracking.chain, p_item_ids: ids,
    });
    if (error || data?.ok !== true) throw new Error(`ENRICHMENT_RESIDUE_SUMMARY_FAILED:${safeStringify(error ?? data)}`);
    residueWaiting = Number(data.waiting ?? 0);
    residueFailed = Number(data.failed ?? 0);
  }
  return { successful, failed, retryable, permanent, errors, residueWaiting, residueFailed };
}

function buildResult(processed: number, stats: {
  successful: number; failed: number; retryable: number; permanent: number;
  errors: Record<string, unknown>[]; residueWaiting?: number; residueFailed?: number;
}, count: number | null, offset: number, limit: number): ChainResult {
  const hasMore = (count ?? 0) > offset + limit;
  return {
    processed,
    successful: stats.successful,
    failed: stats.failed,
    retryable: stats.retryable,
    permanent: stats.permanent,
    has_more: hasMore,
    next_offset: hasMore ? offset + limit : null,
    total: count ?? null,
    errors: stats.errors.length ? stats.errors : undefined,
    residue_waiting: stats.residueWaiting ?? 0,
    residue_failed: stats.residueFailed ?? 0,
  };
}

async function claimBatchResidue<T extends { id: string }>(
  jobId: string, chain: Chain, items: T[],
): Promise<T[]> {
  if (!items.length) return [];
  const { data, error } = await supabase.rpc('d10_claim_enrichment_budget_v1', {
    p_job_id: jobId, p_chain: chain, p_item_ids: items.map((item) => item.id),
    p_stale_seconds: 180,
  });
  if (error) throw new Error(`ENRICHMENT_RESIDUE_CLAIM_FAILED:${safeStringify(error)}`);
  registerSourceClaimCleanup(jobId,chain,data??[]);
  const claimed = new Set((data ?? []).map((row: any) => String(row.item_id)));
  return items.filter((item) => claimed.has(item.id));
}

async function writeBatchOutcome(
  jobId: string, chain: Chain, itemId: string,
  status: 'done'|'no_data'|'retry'|'failed', code: string, detail?: unknown,
  retryAfterSeconds?: number,
  // C-1206-07: the error objects as answered (with the generation requests) for the evidence; detail is their text
  evidenceDetail?: unknown,
) {
  const { error } = await supabase.rpc('d10_record_enrichment_outcome_v1', {
    p_job_id: jobId, p_chain: chain, p_item_id: itemId, p_status: status,
    p_outcome_code: code,
    p_error: detail == null ? null : boundedErrorText(safeStringify(withoutGenerationRequests(detail))),
    p_evidence: {
      ...aiReviewOutcome(evidenceDetail ?? detail),
      ...(status !== 'done' ? { failure: enrichmentFailure(chain, status, code, evidenceDetail) } : {}),
    }, p_retry_after_seconds: status === 'retry' ? retryAfterSeconds ?? 30 : null,
  });
  if (error) throw new Error(`ENRICHMENT_OUTCOME_WRITE_FAILED:${safeStringify(error)}`);
}

// C-1207-10: an item whose every error is a continuation wait - retry without spending an attempt (the wait limit is
// counted only for real deferred runs; at the limit the item and its continuation are closed together, failed)
async function writeBatchWait(jobId: string, chain: Chain, itemId: string,
  wait: { kind: string; counts: boolean; retryAfter: number }, detail: unknown): Promise<string> {
  const { data, error } = await supabase.rpc('d10_record_enrichment_wait_v1', {
    p_job_id: jobId, p_chain: chain, p_item_id: itemId, p_kind: wait.kind, p_counts: wait.counts,
    p_limit: CONTINUATION_WAIT_LIMIT, p_retry_after_seconds: wait.retryAfter,
    p_error: enrichmentFailure(chain, 'retry', 'continuation_pending', detail).reason,
  });
  if (error) throw new Error(`ENRICHMENT_WAIT_WRITE_FAILED:${safeStringify(error)}`);
  return String((data as any)?.status ?? 'retry');
}

// C-1123-34 (25.11.2026): one AI pass per card per analysis. Only the primary item of a card goes to the AI chain;
// another item of the same card in this job (a duplicate redirected to its main card, a word and its form in one
// text) is recorded done / same_card_other_item without an AI call. Before: both were sent (one page -> [bry, bry],
// another page -> a later audit-rewrite pass whose refusal marked a card that already had its accepted example).
// Fail open: if the primary rule cannot be read, every item stays primary (the old behaviour).
async function settleSameCardItems<T extends { id: string }>(jobId: string, chain: Chain, items: T[]):
  Promise<{ primary: T[]; twinsDone: number }> {
  if (items.length === 0) return { primary: items, twinsDone: 0 };
  const { data, error } = await supabase.rpc('d10_same_card_primary_items_v1', {
    p_job_id: jobId, p_chain: chain, p_item_ids: items.map((item) => item.id),
  });
  if (error) {
    console.error('job-enrichment-batch-worker: same-card primary rule unavailable', chain, safeStringify(error));
    return { primary: items, twinsDone: 0 };
  }
  const primaryOf = new Map<string, string>(((data ?? []) as Array<{ item_id: string; primary_item_id: string }>)
    .map((row) => [String(row.item_id), String(row.primary_item_id)]));
  const { primary, twins } = splitSameCardItems(items, primaryOf);
  let twinsDone = 0;
  if (twins.length) {
    const claimed = await claimBatchResidue(jobId, chain, twins.slice(0, RESIDUE_CLAIM_MAX));
    for (const item of claimed) {
      await writeBatchOutcome(jobId, chain, item.id, 'done', SAME_CARD_OTHER_ITEM, { primary_item_id: primaryOf.get(item.id) });
      twinsDone++;
    }
  }
  return { primary, twinsDone };
}

async function residueCounts(jobId: string, chain: Chain, ids: string[]) {
  if (!ids.length) return { waiting: 0, failed: 0 };
  const { data, error } = await supabase.rpc('d10_enrichment_residue_summary_v1', {
    p_job_id: jobId, p_chain: chain, p_item_ids: ids,
  });
  if (error || data?.ok !== true) throw new Error(`ENRICHMENT_RESIDUE_SUMMARY_FAILED:${safeStringify(error ?? data)}`);
  return { waiting: Number(data.waiting ?? 0), failed: Number(data.failed ?? 0) };
}

// Attempt counts of this chain's ledger rows for the page items (missing row
// = attempt 0). Used only to size the aggregate retry batch.
async function residueAttempts(jobId: string, chain: Chain, ids: string[]) {
  const attempts = new Map<string, { status: string | null; attempts: number }>();
  if (!ids.length) return attempts;
  const { data, error } = await supabase.rpc('d10_enrichment_residue_attempts_v1', {
    p_job_id: jobId, p_chain: chain, p_item_ids: ids,
  });
  if (error) throw new Error(`ENRICHMENT_RESIDUE_ATTEMPTS_FAILED:${safeStringify(error)}`);
  for (const row of (data ?? []) as Array<{ item_id: string; status: string | null; attempt_count: number }>) {
    attempts.set(String(row.item_id), { status: row.status ?? null, attempts: Number(row.attempt_count ?? 0) });
  }
  return attempts;
}

// C-1117-04: the usage context of each card from its job item (the first occurrence of the card in this page)
function usageContextsOf(items: any[], key: 'lexeme_id' | 'expression_id'): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const item of items) {
    const id = item?.[key];
    const usage = item?.result_summary?.usage_context;
    if (id && usage && !(id in out)) out[id] = usage;
  }
  return out;
}

// D10 15.10.2026: review rejections (after the one retry in ai-enrichment-worker).
// D10 17.10.2026: + pos_mismatch_filtered (an answer of another part of speech,
// nothing written; ai-enrichment-worker marks the word "for review").
// D10 25.10.2026 (agreed, point 4): the list moved to _shared/d10-review-decisions.ts
// (the same five codes + SELECTED_BM_ARTICLE_REQUIRED, SELECTED_ARTICLE_DEFINITION_MISSING).
const AI_REVIEW_REJECTION=ENRICHMENT_REVIEW_PATTERN;

// C-1114-13: per-item answer of ai-enrichment-worker (processed[]: skipped / translations_written / example_written)
const AI_OUTCOME_CHAINS = new Set<string>(['authoritative_ai_fallback', 'expression_ai_fallback',
  'lexin_example_translation']);
function aiItemOutcomeCode(data: any, identity: string, itemId: string): string | null {
  // C-1114-14: lexin-example-translation-worker answers with the cards it translated an example for
  if (Array.isArray(data?.written_lexeme_ids)) {
    return data.written_lexeme_ids.map(String).includes(identity) ? 'ai_written'
      : (data.kept_lexeme_ids ?? []).map(String).includes(identity) ? 'ai_kept' : 'ai_not_needed';
  }
  const rows: any[] = Array.isArray(data?.processed) ? data.processed : [];
  // C-1123-40: every entry of the card (G7 / example keep write one, a new generation another); a value that was only
  // reviewed and kept (cheap) is told apart from a new generation (ai_kept vs ai_written / ai_example_written)
  const mine = rows.filter((r: any) => r && (String(r.id) === identity || String(r.lexeme_id) === identity ||
    String(r.id) === itemId));
  if (!mine.length || mine.some(r => Array.isArray(r.write_errors) && r.write_errors.length)) return null;
  const fresh = mine.filter((r: any) => r.kept_existing_translation !== true && r.kept_existing_example !== true);
  if (fresh.some((r: any) => Number(r.translations_written ?? 0) > 0)) return 'ai_written';
  if (fresh.some((r: any) => r.example_written === true)) return 'ai_example_written';
  if (mine.some((r: any) => r.kept_existing_translation === true || r.kept_existing_example === true)) return 'ai_kept';
  if (mine.some((r: any) => r.skipped === true || r.kept_dictionary_example === true)) return 'ai_not_needed';
  return null;
}

// C-1117-28: the most items d10_claim_enrichment_residue_v1 accepts in one claim
const RESIDUE_CLAIM_MAX = 30;
// the counted attempts of an item (d10_claim_enrichment_residue_v1 / d10_record_enrichment_outcome_v1: 3)
const ITEM_MAX_ATTEMPTS = 3;
export const isLastAttempt = (earlier: number | undefined): boolean => Number(earlier ?? 0) >= ITEM_MAX_ATTEMPTS - 1;

async function runAggregateResidue<T extends { id: string }>(params: {
  jobId: string; chain: Chain; items: T[];
  identity: (item: T) => string;
  invoke: (items: T[], lastAttempt: string[]) => Promise<WorkerResult>;
}): Promise<{
  successful: number; failed: number; retryable: number; permanent: number;
  errors: Record<string, unknown>[]; residueWaiting: number; residueFailed: number;
}> {
  // An aggregate call carries the residue of the page as one batch. After a
  // whole-batch failure (no item attribution) the retry batch shrinks:
  // whole residue -> half -> single items on the last attempt, highest
  // attempt first, so a poisonous item fails alone (plan §2.3, §6).
  const ledger = await residueAttempts(params.jobId, params.chain, params.items.map((i)=>i.id));
  // C-1117-28 (17.11.2026): one claim takes at most 30 items (d10_claim_enrichment_residue_v1 refuses more:
  // INVALID_ENRICHMENT_RESIDUE_CLAIM). translation_reorder takes ALL token words of the job as one page; a stage-2
  // job had 32 open words -> every page was refused 3 times and skipped. The rest stays residue for the next call.
  const batch = selectAggregateBatch(params.items, ledger).slice(0, RESIDUE_CLAIM_MAX);
  const claimed = await claimBatchResidue(params.jobId,params.chain,batch);
  if (!claimed.length) {
    const residue=await residueCounts(params.jobId,params.chain,params.items.map((i)=>i.id));
    return {successful:0,failed:0,retryable:0,permanent:0,errors:[],residueWaiting:residue.waiting,residueFailed:residue.failed};
  }
  // C-1216-18: the items (by identity) that get no attempt after this one: their refusal is final in this call
  const lastAttempt=claimed.filter((item)=>isLastAttempt(ledger.get(item.id)?.attempts)).map((item)=>params.identity(item));
  const result=await params.invoke(claimed,lastAttempt);
  const rawErrors=Array.isArray(result.data?.errors) ? result.data.errors
    : Array.isArray(result.data?.results) ? result.data.results.filter((r:any)=>
      r?.action==='failed'||r?.ok===false||r?.persisted===false) : [];
  // C-1206-07: matched and stored without the generation requests (they stay in rawErrors for the evidence)
  const errorText=rawErrors.map((e:any)=>safeStringify(withoutGenerationRequests(e)));
  let successful=0,failed=0,retryable=0,permanent=0;
  for(const item of claimed){
    const identity=params.identity(item);
    const matching=errorText.filter((text:string)=>text.includes(identity)||text.includes(item.id));
    const matchingRaw=rawErrors.filter((_e:any,i:number)=>errorText[i].includes(identity)||errorText[i].includes(item.id));
    const sourceNoData=matching.length>0 && matching.every((text:string)=>
      text.toLowerCase().includes('no_source_article')||text.toLowerCase().includes('no results'));
    // D10 15.10.2026 (agreed): an AI translation rejected by the review model
    // twice is not a failure of the job: the word is marked "for review" by
    // ai-enrichment-worker and the outcome is recorded as "no data".
    // C-1217-11: a card without a confirmed part of speech gets no AI example: the refusal of its Lexin sentences is final
    const noFallback=isPosUnconfirmedItem((item as any).result_summary);
    const reviewRejected=matching.length>0 && matching.every((text:string)=>AI_REVIEW_REJECTION.test(text)||
      (noFallback && text.includes('LEXIN_EXAMPLE_REFUSED:')));
    const noData=sourceNoData||reviewRejected;
    const unknownWholeBatch=!result.ok || (rawErrors.length>0 && matching.length===0 &&
      Number(result.data?.error_count??result.data?.failed??0)>=claimed.length);
    const itemDetail=matching.length?matching:result.data;
    // C-1207-10: a continuation wait (budget / next call / claimed / review timeout) is not a failed attempt
    const wait=matching.length>0?continuationWaitOf(matching):null;
    if(wait){
      failed++;
      const waitStatus=await writeBatchWait(params.jobId,params.chain,item.id,wait,itemDetail);
      if(waitStatus==='failed')permanent++;else retryable++;
      continue;
    }
    const retry=isRetryable(result.status,itemDetail);
    // An unattributed failure of a multi-item batch never fails its members:
    // they are retried in a smaller batch (see aggregateItemOutcome).
    const outcome=aggregateItemOutcome({batchSize:claimed.length,matchedErrors:matching.length,
      noData,unattributedFailure:unknownWholeBatch,retryable:retry});
    if(outcome.status==='no_data'){
      successful++;
      await writeBatchOutcome(params.jobId,params.chain,item.id,'no_data',
        reviewRejected&&!sourceNoData?'ai_review_rejected':outcome.code,matching,undefined,matchingRaw);
    }else if(outcome.status==='retry'||outcome.status==='failed'){
      failed++;
      if(outcome.status==='retry')retryable++;else permanent++;
      const delay=retry?retryDelaySeconds({...result,data:itemDetail}):5;
      await writeBatchOutcome(params.jobId,params.chain,item.id,outcome.status,outcome.code,itemDetail,delay,
        matching.length?matchingRaw:undefined);
    }else{
      // C-1114-13: the AI chains record what AI really did for the item (ai_written = translations written,
      // ai_example_written = only an example, ai_not_needed = nothing was missing, e.g. a Lexin translation exists);
      // the job window counts it (get_job_chain_progress)
      const aiCode=AI_OUTCOME_CHAINS.has(params.chain)?aiItemOutcomeCode(result.data,identity,item.id):null;
      if (!aiCode && AI_OUTCOME_CHAINS.has(params.chain)) {   // C-1217-11: the example fallback of the Lexin chain too
        failed++;
        retryable++;
        await writeBatchOutcome(params.jobId, params.chain, item.id, 'retry', 'ai_item_result_missing',
          { id: item.id, identity }, 5);
        continue;
      }
      successful++;
      await writeBatchOutcome(params.jobId,params.chain,item.id,'done',aiCode??outcome.code,result.data);
    }
  }
  const residue=await residueCounts(params.jobId,params.chain,params.items.map((i)=>i.id));
  return {successful,failed,retryable,permanent,errors:rawErrors,residueWaiting:residue.waiting,residueFailed:residue.failed};
}

// ----------------------------------------------------------------------------
// Ordbokene enrichment
// ----------------------------------------------------------------------------
async function enqueueOrdbokeneEnrichment(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  const { data: promotedItems, error, count } = await supabase
    .from('lexeme_processing_items')
    .select('id, expression_id, lexeme_id, normalized_lemma, surface_form, match_type, current_stage, result_summary', { count: 'exact' })
    .eq('job_id', jobId)
    .in('current_stage', ['semantic_audit','admission_gate'])
    .or('expression_id.not.is.null,lexeme_id.not.is.null')
    .order('id', { ascending: true })
    .range(offset, offset + limit - 1);

  if (error) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_items', error: safeStringify(error) }] };

  const pageRows=promotedItems??[];
  const admissionIds=pageRows.filter((item:any)=>item.current_stage==='admission_gate')
    .map((item:any)=>item.id);
  const {data: familyIds,error: familyError}=admissionIds.length
    ? await supabase.rpc('d10_job_family_item_ids_v1',{p_job_id:jobId,p_item_ids:admissionIds})
    : {data:[],error:null};
  if (familyError) return { ...EMPTY_RESULT, failed: 1, retryable: 1,
    errors: [{ stage: 'load_family_selector', error: safeStringify(familyError) }] };
  const familyItemIds=new Set((familyIds??[]).map((id:any)=>String(id)));
  const items = pageRows.filter((item:any) =>
    (item.current_stage==='semantic_audit'||
      (item.current_stage==='admission_gate'&&familyItemIds.has(String(item.id))))&&
    (item.normalized_lemma ?? item.surface_form));

  // Keep the POS and the exact article established by the lexical check.
  // Expression candidates deliberately have no lexeme ID yet.
  const lexemeIds = [...new Set(items.map((item) => item.lexeme_id).filter(Boolean))];
  const { data: posRows, error: posError } = lexemeIds.length
    ? await supabase.from('lexemes').select('id, pos').in('id', lexemeIds)
    : { data: [], error: null };
  if (posError) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_pos', error: safeStringify(posError) }] };
  const posByLexeme = new Map((posRows ?? []).map((row: any) => [row.id, row.pos]));

  const { data: articleChecks, error: checksError } = items.length
    ? await supabase.from('lexeme_source_checks')
      .select('item_id, evidence, registered_entry')
      .in('item_id', items.map((item) => item.id))
      .eq('source', 'Ordbokene')
    : { data: [], error: null };
  if (checksError) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_article_checks', error: safeStringify(checksError) }] };
  const articleByItem = new Map<string, {articleId:number;parentArticleId:number|null}>();
  for (const check of articleChecks ?? []) {
    const preview = (check.evidence as any)?.raw_preview;
    const ids = preview?.article_ids;
    if (check.registered_entry === true && preview?.dictionary_code === 'bm' &&
      Array.isArray(ids) && ids.length === 1 && Number.isSafeInteger(Number(ids[0]))) {
      const parent=Number(preview?.parent_article_id);
      articleByItem.set(check.item_id, {articleId:Number(ids[0]),
        parentArticleId:Number.isSafeInteger(parent)?parent:null});
    }
  }

  // D10 14.11.2026 (C-1114-02, rule D15): the article is fetched once per analysis — fresh_since = start of the job
  // (whichever step comes first, this chain or the family step, fetches it; the other reuses it).
  const { data: jobRow } = await supabase.from('lexeme_processing_jobs').select('created_at').eq('id', jobId).maybeSingle();
  const freshSince = typeof jobRow?.created_at === 'string' ? jobRow.created_at : null;

  const stats = await runChunked(items, CONCURRENCY, (item) => {
    const lemma = item.normalized_lemma ?? item.surface_form;
    const isLexeme = item.match_type === 'token' && Boolean(item.lexeme_id);
    return callWorkerJson('ordbokene-lexeme-pipeline-worker', {
      lemma,
      parent_lexeme_id: isLexeme ? item.lexeme_id : null,
      entity_mode: isLexeme ? 'lexeme' : 'expression',
      pos: isLexeme ? posByLexeme.get(item.lexeme_id) ?? null : null,
      expression_id: item.expression_id ?? null,
      article_id: articleByItem.get(item.id)?.articleId ?? null,
      parent_article_id: articleByItem.get(item.id)?.parentArticleId ?? null,
      dictionary_code: 'bm',
      dry_run: false,
      // without the job start (should not happen) the old behaviour: always fetch again
      ...(freshSince ? { force_refresh: false, fresh_since: freshSince } : { force_refresh: true }),
    }, ORDBOKENE_PIPELINE_TIMEOUT_MS);
  }, { jobId, chain: 'ordbokene', itemId: (item) => item.id });

  return buildResult(items.length, stats, count, offset, limit);
}

// ----------------------------------------------------------------------------
// NAOB enrichment (expression-only)
// ----------------------------------------------------------------------------
// The SQL page includes promoted expressions and gray family items admitted for this job.
async function loadExpressionEnrichmentPage(jobId: string, offset: number, limit: number) {
  const { data, error } = await supabase.rpc('d10_family_enrichment_items_page_v1', {
    p_job_id: jobId, p_offset: offset, p_limit: limit,
  });
  if (error || data?.ok !== true || !Array.isArray(data?.items) ||
      !Number.isInteger(data?.total)) {
    throw new Error(`FAMILY_ENRICHMENT_PAGE_FAILED:${safeStringify(error ?? data)}`);
  }
  return { items: data.items as Array<{ id: string; expression_id: string;
    normalized_lemma: string | null; surface_form: string | null; match_type: string; current_stage: string }>,
    count: data.total as number };
}

// D10 12.11.2026 (agreed, rule D15): start of the job = "fresh since" for the
// source caches: a page this analysis already fetched is read from the cache.
async function jobStartedAt(jobId: string): Promise<string | null> {
  const { data, error } = await supabase.from('lexeme_processing_jobs')
    .select('created_at').eq('id', jobId).maybeSingle();
  if (error || !data?.created_at) return null;
  return String(data.created_at);
}

async function enqueueNaobEnrichment(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  let promotedItems: Array<{ id: string; expression_id: string;
    normalized_lemma: string | null; surface_form: string | null; match_type: string; current_stage: string }>;
  let count: number;
  try {
    ({ items: promotedItems, count } = await loadExpressionEnrichmentPage(jobId, offset, limit));
  } catch (error) { throwIfSourceDeferred();
    return { ...EMPTY_RESULT, failed: 1, retryable: 1,
      errors: [{ stage: 'load_family_expression_items', error: safeStringify(error) }] };
  }

  const items = (promotedItems ?? []).filter((item) => item.normalized_lemma ?? item.surface_form);
  // D10 12.11.2026 (D15): was force_refresh: true (every expression and every
  // candidate slug fetched the page again and re-parsed all its glosses: 312k
  // gloss rewrites, query 477). Now each page once per job (fresh_since = job
  // start). Without a job start (read error) the old behaviour is kept.
  const freshSince = await jobStartedAt(jobId);

  // D10 12.11.2026 (agreed, tempo 3b): the whole page goes to
  // naob-expression-batch-worker in ONE call (was: one naob-pipeline-worker call
  // per expression -> batch-worker -> one extractor call per page variant; the
  // Supabase limit on function -> function calls stopped the chain every 4-5
  // pages, job ceb88be2). Same ledger: claim, one outcome per item, residue.
  const stats = {
    successful: 0, failed: 0, retryable: 0, permanent: 0,
    errors: [] as Record<string, unknown>[], residueWaiting: 0, residueFailed: 0,
  };
  const claimed = await claimBatchResidue(jobId, 'naob', items);
  if (claimed.length) {
    const call = await callWorkerJson('naob-expression-batch-worker', {
      expressions: claimed.map((item) => ({ expression_lemma: item.normalized_lemma ?? item.surface_form })),
      update_catalog: true,
      ...(freshSince ? { fresh_since: freshSince } : { force_refresh: true }),
    }, NAOB_BATCH_TIMEOUT_MS);
    const results = call.ok && Array.isArray(call.data?.results) &&
        call.data.results.length === claimed.length ? call.data.results : null;
    for (let k = 0; k < claimed.length; k++) {
      const item = claimed[k];
      const answer = results ? results[k] : null;
      // C-1207-05 (decided 07.12.2026, D73): the outcome is read from the answer's own fields, not from words in it.
      // matched -> found; not matched after every candidate page answered -> no_data (not in these NAOB articles);
      // not matched while a candidate page failed -> retry (a failed read is not "not in the source").
      const attempts = Array.isArray(answer?.attempts) ? answer.attempts : [];
      if (answer && answer.ok !== false && answer.matched === false && attempts.some((a: any) => a?.ok === false)) {
        stats.failed++;
        stats.retryable++;
        await writeBatchOutcome(jobId, 'naob', item.id, 'retry', 'naob_candidate_page_failed',
          { error: 'NAOB_CANDIDATE_PAGE_FAILED', failed_slugs: attempts.filter((a: any) => a?.ok === false).map((a: any) => a?.naob_slug ?? null) },
          60, answer);
        stats.errors.push({ item, retryable: true, status: 503, data: { error: 'NAOB_CANDIDATE_PAGE_FAILED' } });
        continue;
      }
      if (answer && answer.ok !== false) {
        stats.successful++;
        const text = JSON.stringify(answer).toLowerCase();
        const noData = answer.matched === false || (answer.skipped === true &&
          (text.includes('no result') || text.includes('not found') || text.includes('nothing to'))) ||
          text.includes('no_source_article');
        const code = answer.matched === true ? 'naob_expression_found'
          : answer.matched === false ? 'naob_expression_not_found'
          : noData ? 'source_no_data' : 'worker_completed';
        await writeBatchOutcome(jobId, 'naob', item.id, noData ? 'no_data' : 'done', code, answer);
        continue;
      }
      // Without per-item answers (call failed / malformed) every claimed item gets
      // the call's own result, as a failed single call did before.
      const result: WorkerResult = answer
        ? { ok: false, status: Number(answer.status ?? 500), data: answer }
        : { ok: false, status: call.status, data: call.data };
      const retry = isRetryable(result.status, result.data);
      stats.failed++;
      if (retry) stats.retryable++; else stats.permanent++;
      await writeBatchOutcome(jobId, 'naob', item.id, retry ? 'retry' : 'failed',
        retry ? 'retryable_worker_error' : 'permanent_worker_error', result.data,
        retry ? retryDelaySeconds(result) : undefined);
      stats.errors.push({ item, retryable: retry, status: result.status, data: result.data });
    }
  }
  const residue = await residueCounts(jobId, 'naob', items.map((item) => item.id));
  stats.residueWaiting = residue.waiting;
  stats.residueFailed = residue.failed;

  return buildResult(items.length, stats, count, offset, limit);
}

// ----------------------------------------------------------------------------
// NAOB synonyms (uttrykksbetydning glosses)
//
// Та же логика подбора slug'а из леммы, что и в naob-pipeline-worker
// (buildCandidateSlugs) — здесь она используется не для запроса к NAOB
// напрямую, а только для поиска уже закэшированной статьи в
// naob_article_cache (её туда кладёт предыдущая, 'naob'-цепочка,
// отработавшая раньше в этом же тике round-robin'а). Если совпадения нет
// — считаем item пропущенным (успех, не ошибка): значит и 'naob'-цепочка
// для него не нашла статью.
// ----------------------------------------------------------------------------

function normalizeSlugKey(value: string): string {
  return value.toLowerCase().trim().replace(/\s+/g, ' ');
}

function buildCandidateSlugs(expressionLemma: string, sourceLemma?: string | null): string[] {
  const parts = normalizeSlugKey(expressionLemma).split(' ').filter(Boolean);
  const candidates = new Set<string>();

  // C-1207-01: every homograph address from _1 on (was word, word_2, word_3: word_1 never matched)
  const suffixes = ['', '_1', '_2', '_3', '_4'];
  if (sourceLemma) {
    const source = normalizeSlugKey(sourceLemma);
    for (const suffix of suffixes) candidates.add(`${source}${suffix}`);
  }

  for (const part of parts) {
    for (const suffix of suffixes) candidates.add(`${part}${suffix}`);
  }

  return Array.from(candidates);
}

async function enqueueNaobSynonymsEnrichment(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  let promotedItems: Array<{ id: string; expression_id: string;
    normalized_lemma: string | null; surface_form: string | null; match_type: string; current_stage: string }>;
  let count: number;
  try {
    ({ items: promotedItems, count } = await loadExpressionEnrichmentPage(jobId, offset, limit));
  } catch (error) { throwIfSourceDeferred();
    return { ...EMPTY_RESULT, failed: 1, retryable: 1,
      errors: [{ stage: 'load_family_expression_items', error: safeStringify(error) }] };
  }

  const items = (promotedItems ?? []).filter((item) => item.expression_id && (item.normalized_lemma ?? item.surface_form));

  if (items.length === 0) {
    const hasMore = (count ?? 0) > offset + limit;
    return { ...EMPTY_RESULT, has_more: hasMore, next_offset: hasMore ? offset + limit : null, total: count ?? null };
  }

  const expressionIds = items.map((item) => item.expression_id as string);

  const { data: catalogRows } = await supabase
    .from('expression_catalog')
    .select('id, root_lemma')
    .in('id', expressionIds);

  const rootLemmaByExpressionId = new Map<string, string | null>();
  for (const row of catalogRows ?? []) {
    rootLemmaByExpressionId.set(row.id, row.root_lemma ?? null);
  }

  // D10 12.11.2026 (D15): a page fetched by this job was already parsed for its
  // glosses at that fetch (naob-structure-extractor starts the extractor); it is
  // not parsed again for every expression. Within one call a slug is parsed once.
  const freshSince = await jobStartedAt(jobId);
  const parsedThisCall = new Set<string>();

  const stats = await runChunked(items, CONCURRENCY, async (item) => {
    const expressionLemma = normalizeSlugKey(item.normalized_lemma ?? item.surface_form ?? '');
    const rootLemma = rootLemmaByExpressionId.get(item.expression_id as string) ?? null;
    const candidateSlugs = buildCandidateSlugs(expressionLemma, rootLemma);

    if (candidateSlugs.length === 0) {
      return { ok: true, status: 200, data: { skipped: true, reason: 'no_candidate_slugs' } };
    }

    // C-1207-01 (decided 07.12.2026): no choice by fetch time. Before, only the candidate page fetched last was taken
    // (limit 1 by fetched_at) - after a renumbering that can be any homograph. Now every cached candidate page is
    // handled alike: fetched in this job -> already parsed at its fetch; otherwise parsed once per call.
    const { data: cached, error: cachedError } = await supabase
      .from('naob_article_cache')
      .select('normalized_key, fetched_at')
      .in('normalized_key', candidateSlugs);
    if (cachedError) {
      return { ok: false, status: 503,
        data: { error: `NAOB_CACHE_READ_FAILED (temporarily unavailable, retry): ${cachedError.message}` } };
    }

    if (!cached?.length) {
      // Статья ещё не в кэше — вероятно, и 'naob'-цепочка не нашла для
      // этого item'а совпадения. Не ошибка, просто нечего извлекать.
      return { ok: true, status: 200, data: { skipped: true, reason: 'not_in_naob_cache' } };
    }

    const pages: Array<Record<string, unknown>> = [];
    for (const row of [...cached].sort((x, y) => String(x.normalized_key).localeCompare(String(y.normalized_key)))) {
      const slug = String(row.normalized_key);
      const fetchedAt = row.fetched_at ? Date.parse(String(row.fetched_at)) : NaN;
      if (freshSince && Number.isFinite(fetchedAt) && fetchedAt >= Date.parse(freshSince)) {
        pages.push({ naob_slug: slug, skipped: true, reason: 'parsed_at_fetch_in_this_job' });
        continue;
      }
      if (parsedThisCall.has(slug)) {
        pages.push({ naob_slug: slug, skipped: true, reason: 'parsed_in_this_call' });
        continue;
      }
      parsedThisCall.add(slug);
      const result = await callWorkerJson('naob-synonym-extractor', { naob_slug: slug, dry_run: false });
      if (!result.ok) return result;
      pages.push({ naob_slug: slug, extracted: true, data: result.data });
    }
    return { ok: true, status: 200, data: pages.some((x) => x.extracted)
      ? { pages } : { skipped: true, reason: 'parsed_at_fetch_in_this_job', pages } };
  }, { jobId, chain: 'naob_synonyms', itemId: (item) => item.id });

  return buildResult(items.length, stats, count, offset, limit);
}

// ----------------------------------------------------------------------------
// Lexeme translation (Lexin) — зеркало enqueueExpressionTranslationEnrichment,
// но для обычных однословных лексем (match_type='token'), а не выражений.
//
// authoritative-enrichment-pipeline-worker (цепочка 'authoritative') НЕ
// пишет entity_translations для item_type='lexeme' — только verification
// evidence (Ordbokene/NAOB "есть ли слово в словаре"). lexin-enrichment-worker
// нужно вызывать явно, отдельной цепочкой, иначе Lexin primary-переводы для
// обычных слов никогда не появляются автоматически.
// ----------------------------------------------------------------------------
async function enqueueLexemeTranslationEnrichment(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  const { data: promotedItems, error, count } = await supabase
    .from('lexeme_processing_items')
    .select('id, lexeme_id, normalized_lemma, surface_form, match_type, result_summary', { count: 'exact' })
    .eq('job_id', jobId)
    .eq('current_stage', 'semantic_audit')
    .not('lexeme_id', 'is', null)
    .eq('match_type', 'token')
    .order('id', { ascending: true })
    .range(offset, offset + limit - 1);

  if (error) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_items', error: safeStringify(error) }] };

  const rawItems = (promotedItems ?? []).filter((item) => item.lexeme_id && (item.normalized_lemma ?? item.surface_form));

  // ФИКС (дедупликация, 11.07.2026): один и тот же lexeme_id может
  // встретиться в нескольких items этой страницы — слово, повторяющееся
  // N раз в исходном тексте, создаёт N отдельных items в
  // lexeme_processing_items, но lexeme_id у них один и тот же. Без
  // дедупа lexin-enrichment-worker вызывался бы по разу на каждое
  // повторение — лишние HTTP-вызовы, лишние обращения к Lexin, лишние
  // upsert'ы в entity_translations с одинаковыми данными. Дедуп по
  // lexeme_id перед runChunked гарантирует один внешний вызов на
  // уникальное слово, независимо от того, сколько раз оно встретилось в
  // тексте. Пагинация (count/offset/limit) остаётся по сырым строкам
  // lexeme_processing_items — это отдельный, независимый механизм.
  const uniqueByLexemeId = new Map<string, any>();
  for (const item of rawItems) {
    if (!uniqueByLexemeId.has(item.lexeme_id as string)) {
      uniqueByLexemeId.set(item.lexeme_id as string, item);
    }
  }
  const items = [...uniqueByLexemeId.values()];
  // C-1117-17: Lexin answers saved since the job start (the source check) are reused by the translation worker
  const freshSince = await jobStartedAt(jobId);

  const stats = await runChunked(items, CONCURRENCY, (item) => {
    const lemma = item.normalized_lemma ?? item.surface_form;
    return callWorkerJson('lexin-enrichment-worker', { lexeme_id: item.lexeme_id, lemma, dry_run: false,
      ...(freshSince ? { fresh_since: freshSince } : {}) });
  }, { jobId, chain: 'lexeme_translation', itemId: (item) => item.id });

  return buildResult(items.length, stats, count, offset, limit);
}

// ----------------------------------------------------------------------------
// Expression translation (Lexin)
// ----------------------------------------------------------------------------
async function enqueueExpressionTranslationEnrichment(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  let promotedItems: Array<{ id: string; expression_id: string;
    normalized_lemma: string | null; surface_form: string | null; match_type: string; current_stage: string }>;
  let count: number;
  try {
    ({ items: promotedItems, count } = await loadExpressionEnrichmentPage(jobId, offset, limit));
  } catch (error) { throwIfSourceDeferred();
    return { ...EMPTY_RESULT, failed: 1, retryable: 1,
      errors: [{ stage: 'load_family_expression_items', error: safeStringify(error) }] };
  }

  const rawItems = (promotedItems ?? []).filter((item) => item.expression_id && (item.normalized_lemma ?? item.surface_form));

  // ФИКС (та же дедупликация, что и в enqueueLexemeTranslationEnrichment,
  // 11.07.2026): одно и то же выражение, повторяющееся в тексте, создаёт
  // несколько items с одним и тем же expression_id — дедуп перед
  // runChunked гарантирует один вызов lexin-enrichment-worker на
  // уникальное выражение.
  const uniqueByExpressionId = new Map<string, any>();
  for (const item of rawItems) {
    if (!uniqueByExpressionId.has(item.expression_id as string)) {
      uniqueByExpressionId.set(item.expression_id as string, item);
    }
  }
  const items = [...uniqueByExpressionId.values()];
  const freshSince = await jobStartedAt(jobId);   // C-1117-17

  const stats = await runChunked(items, CONCURRENCY, (item) => {
    const expressionLemma = item.normalized_lemma ?? item.surface_form;
    return callWorkerJson('lexin-enrichment-worker', { expression_id: item.expression_id, lemma: expressionLemma, dry_run: false,
      ...(freshSince ? { fresh_since: freshSince } : {}) });
  }, { jobId, chain: 'expression_translation', itemId: (item) => item.id });

  return buildResult(items.length, stats, count, offset, limit);
}

// ----------------------------------------------------------------------------
// Expression AI-fallback
//
// ФИКС: раньше вызывал ai-enrichment-worker ОТДЕЛЬНО на каждый item
// (через runChunked/callWorkerJson, до CONCURRENCY=3 параллельно, но
// каждый — свой HTTP-запрос и свой отдельный вызов к Gemini). Теперь один
// запрос к ai-enrichment-worker с МАССИВОМ expression_ids — сама функция
// внутри батчит вызовы к Gemini (см. ai-enrichment-worker v2), экономя на
// промпт-оверхеде.
// ----------------------------------------------------------------------------
// C-1207-18: the long continuation step - the batch worker calls ai-enrichment-worker with this review window ONLY for the
// items that wait for a review continuation (one call each, at most LONG_CONTINUATION_ITEMS at a time = at most two high
// reviews at once, the parallelism measured in 1085); the other items of the page are NOT called in this step - they are
// reported as waiting (never page_done) and go in the next ordinary step. The call waits for the window, the preparation
// and the write margin.
const LONG_CONTINUATION_ITEMS = 2;
const LONG_CONTINUATION_CALL_TIMEOUT_MS = 75000;
export function continuationWindowOf(raw: unknown): number | null {
  const n = Number(raw);
  return Number.isInteger(n) && n >= 30000 && n <= 60000 ? n : null;
}
export async function enqueueExpressionAiFallbackEnrichment(jobId: string, offset: number, limit: number,
  continuationWindowMs: number | null = null): Promise<ChainResult> {
  let promotedItems: Array<{ id: string; expression_id: string;
    normalized_lemma: string | null; surface_form: string | null; match_type: string; current_stage: string }>;
  let count: number;
  try {
    ({ items: promotedItems, count } = await loadExpressionEnrichmentPage(jobId, offset, limit));
  } catch (error) { throwIfSourceDeferred();
    return { ...EMPTY_RESULT, failed: 1, retryable: 1,
      errors: [{ stage: 'load_family_expression_items', error: safeStringify(error) }] };
  }

  // D10 plan C (rule R6, 13.10.2026): gray family members are enriched like
  // admitted expressions, AI fallback included (expressions mostly have no
  // Lexin translation). The page holds only admitted expressions and this
  // job's gray family items (d10_family_enrichment_items_page_v1).
  // Previously: AI fallback only for current_stage = 'semantic_audit'.
  const items = (promotedItems ?? []).filter((item) =>
    item.expression_id &&
    (item.current_stage === 'semantic_audit' || item.current_stage === 'admission_gate'));
  if (items.length === 0) {
    const hasMore = (count ?? 0) > offset + limit;
    return { ...EMPTY_RESULT, has_more: hasMore, next_offset: hasMore ? offset + limit : null, total: count ?? null };
  }

  // D10 12.11.2026 (agreed, tempo): the page (up to 15) goes to
  // ai-enrichment-worker as parallel calls of up to 5 (AI_EXPRESSION_CALL_SIZE)
  // - well inside one call's 40 s (8 per call stood at the limit). Each part keeps its own ledger, retry and batch shrinking
  // (runAggregateResidue); the parts hold different items.
  // C-1123-34: one AI pass per card per analysis - before, twins could even run in two parallel parts
  const same = await settleSameCardItems(jobId, 'expression_ai_fallback', items);
  let primaryItems = same.primary;
  // C-1207-18: items that wait for a review continuation go to their own long calls (the first LONG_CONTINUATION_ITEMS);
  // a read error of the list means "none": the page runs as before
  let longItems: typeof items = [];
  let waitingForOrdinary: typeof items = [];
  if (continuationWindowMs !== null) {
    const { data: openIds, error: openError } = await supabase.rpc('d10_job_open_review_continuations_v1', { p_job_id: jobId });
    if (openError) console.warn('job-enrichment-batch-worker: open continuations unavailable', safeStringify(openError));
    const open = new Set<string>(Array.isArray(openIds) ? openIds.map(String) : []);
    ({ longItems, waitingForOrdinary } = splitLongStep(primaryItems, open));
    if (longItems.length) primaryItems = [];   // a long step runs only the continuations
  }
  const parts: typeof items[] = [];
  for (let i = 0; i < primaryItems.length; i += AI_EXPRESSION_CALL_SIZE) parts.push(primaryItems.slice(i, i + AI_EXPRESSION_CALL_SIZE));
  const partStats = await Promise.all([...parts.map((part) => runAggregateResidue({jobId,chain:'expression_ai_fallback',items:part,
    identity:(item)=>item.expression_id,
    // C-1201-15: job_id as for the words - the AI content retire history (C-1201-07) and review marks name the job
    invoke:(selected,lastAttempt)=>callWorkerJson('ai-enrichment-worker',{
      expression_ids:selected.map((item)=>item.expression_id),job_id:jobId,dry_run:false,audit_rewrite_ai:true,
      final_attempt_ids:lastAttempt,
      usage_contexts:usageContextsOf(selected,'expression_id')}, 40000)})),
    ...longItems.map((item) => runAggregateResidue({jobId,chain:'expression_ai_fallback',items:[item],
      identity:(x)=>x.expression_id,
      invoke:(selected,lastAttempt)=>callWorkerJson('ai-enrichment-worker',{
        expression_ids:selected.map((x)=>x.expression_id),job_id:jobId,dry_run:false,audit_rewrite_ai:true,
        final_attempt_ids:lastAttempt,
        continuation_window_ms:continuationWindowMs,
        usage_contexts:usageContextsOf(selected,'expression_id')}, LONG_CONTINUATION_CALL_TIMEOUT_MS)}))]);
  const stats = partStats.reduce((sum, s) => ({
    successful: sum.successful + s.successful, failed: sum.failed + s.failed,
    retryable: sum.retryable + s.retryable, permanent: sum.permanent + s.permanent,
    errors: [...sum.errors, ...s.errors],
    residueWaiting: sum.residueWaiting + s.residueWaiting, residueFailed: sum.residueFailed + s.residueFailed,
  }), { successful: 0, failed: 0, retryable: 0, permanent: 0, errors: [] as Record<string, unknown>[],
    residueWaiting: 0, residueFailed: 0 });
  stats.successful += same.twinsDone;
  // C-1207-18: the items left for the next ordinary step keep the page open (their real residue; a read error = all wait)
  let longStep: Record<string, unknown> | null = null;
  if (longItems.length) {
    let waiting = waitingForOrdinary.length, failed = 0;
    try { ({ waiting, failed } = await residueCounts(jobId, 'expression_ai_fallback', waitingForOrdinary.map((item) => item.id))); }
    catch (e) { throwIfSourceDeferred(); console.warn('job-enrichment-batch-worker: residue of the skipped items unknown', safeStringify(e)); }
    stats.residueWaiting += waiting; stats.residueFailed += failed;
    longStep = { items: longItems.length, skipped_waiting: waiting };
  }
  // C-1207-10: review continuations of items that already have a final outcome are closed (they never hold the job)
  const { error: reconcileError } = await supabase.rpc('d10_ai_review_continuation_reconcile_v1', { p_job_id: jobId });
  if (reconcileError) console.error('job-enrichment-batch-worker: continuation reconcile failed', safeStringify(reconcileError));

  const built = buildResult(items.length, stats, count, offset, limit);
  return longStep ? { ...built, long_step: longStep } as ChainResult : built;
}
/** C-1207-18: the long step takes at most LONG_CONTINUATION_ITEMS items with an open continuation; the rest of the page
 * waits for the ordinary step. No open continuation on this page -> nothing is long (the page runs as an ordinary step). */
export function splitLongStep<T extends { expression_id: string | null }>(items: T[], open: Set<string>):
  { longItems: T[]; waitingForOrdinary: T[] } {
  const longItems = items.filter((item) => open.has(String(item.expression_id))).slice(0, LONG_CONTINUATION_ITEMS);
  return { longItems, waitingForOrdinary: longItems.length ? items.filter((item) => !longItems.includes(item)) : [] };
}

// ----------------------------------------------------------------------------
// Authoritative verification (lexemes) + AI-fallback
// ----------------------------------------------------------------------------
// C-1117-10 (agreed 17.11.2026): for a WORD the authoritative worker only fetched the Ordbokene article again with
// force_refresh (the "ordbokene" chain of this job has already fetched and processed it), called NAOB without an
// expression lemma (always refused: "expression_lemma is required") and promoted nothing (promotion is for
// expressions only); nothing it returned was stored. The call is switched off; every item is recorded as done, so
// the chain order, the job state and the progress stay as they were. true = the old behaviour.
const AUTHORITATIVE_LEXEME_CALL_ENABLED = false;

async function enqueueAuthoritativeEnrichment(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  const { data: promotedItems, error, count } = await supabase
    .from('lexeme_processing_items')
    .select('id, lexeme_id, normalized_lemma, surface_form, match_type, result_summary', { count: 'exact' })
    .eq('job_id', jobId)
    .eq('current_stage', 'semantic_audit')
    .not('lexeme_id', 'is', null)
    .eq('match_type', 'token')
    .order('id', { ascending: true })
    .range(offset, offset + limit - 1);

  if (error) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_items', error: safeStringify(error) }] };

  const items = (promotedItems ?? []).filter((item) => item.lexeme_id && (item.normalized_lemma ?? item.surface_form));

  // D10 15.10.2026 (B3): pass the POS of the card and the exact Bokmål
  // article of the item's lexical check, as the ordbokene chain does.
  const lexemeIds = [...new Set(items.map((item) => item.lexeme_id).filter(Boolean))];
  const { data: posRows, error: posError } = lexemeIds.length
    ? await supabase.from('lexemes').select('id, pos').in('id', lexemeIds)
    : { data: [], error: null };
  if (posError) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_pos', error: safeStringify(posError) }] };
  const posByLexeme = new Map((posRows ?? []).map((row: any) => [row.id, row.pos]));
  const { data: articleChecks, error: checksError } = items.length
    ? await supabase.from('lexeme_source_checks')
      .select('item_id, evidence, registered_entry')
      .in('item_id', items.map((item) => item.id))
      .eq('source', 'Ordbokene')
    : { data: [], error: null };
  if (checksError) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_article_checks', error: safeStringify(checksError) }] };
  const articleByItem = new Map<string, number>();
  for (const check of articleChecks ?? []) {
    const preview = (check.evidence as any)?.raw_preview;
    const ids = preview?.article_ids;
    if (check.registered_entry === true && preview?.dictionary_code === 'bm' &&
      Array.isArray(ids) && ids.length === 1 && Number.isSafeInteger(Number(ids[0]))) {
      articleByItem.set(check.item_id, Number(ids[0]));
    }
  }

  const stats = await runChunked(items, CONCURRENCY, async (item) => {
    if (!AUTHORITATIVE_LEXEME_CALL_ENABLED) {
      return { ok: true, status: 200, data: { skipped_call: 'C-1117-10', reason: 'duplicate of the ordbokene chain' } };
    }
    const lemma = item.normalized_lemma ?? item.surface_form;
    return callWorkerJson('authoritative-enrichment-pipeline-worker', { item_type: 'lexeme', lemma, lexeme_id: item.lexeme_id,
      pos: posByLexeme.get(item.lexeme_id) ?? undefined,
      article_id: articleByItem.get(item.id) ?? undefined,
      force_refresh: true });
  }, { jobId, chain: 'authoritative', itemId: (item) => item.id });

  return buildResult(items.length, stats, count, offset, limit);
}

export async function enqueueAiFallbackEnrichment(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  const { data: promotedItems, error, count } = await supabase
    .from('lexeme_processing_items')
    .select('id, lexeme_id, normalized_lemma, surface_form, match_type, result_summary', { count: 'exact' })
    .eq('job_id', jobId)
    .eq('current_stage', 'semantic_audit')
    .not('lexeme_id', 'is', null)
    .eq('match_type', 'token')
    .order('id', { ascending: true })
    .range(offset, offset + limit - 1);

  if (error) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_items', error: safeStringify(error) }] };

  const items = (promotedItems ?? []).filter((item) => item.lexeme_id);
  if (items.length === 0) {
    const hasMore = (count ?? 0) > offset + limit;
    return { ...EMPTY_RESULT, has_more: hasMore, next_offset: hasMore ? offset + limit : null, total: count ?? null };
  }

  // C-1123-30 (25.11.2026): the card's part of speech was not confirmed by the fresh check of this job (C-1113-18,
  // grey card). Its AI path could only end in SELECTED_BM_ARTICLE_REQUIRED / POS_SCOPED_SOURCE_MISSING (nothing to
  // translate from), which the report showed as "AI rejected" next to the real cause. Such items are recorded at once
  // as no_data / pos_unconfirmed_skipped (claimed first, like every outcome) and not sent to ai-enrichment-worker; the
  // report keeps one row "part of speech not confirmed". Existing translations of the card are not touched.
  const skipped = items.filter((item) => isPosUnconfirmedItem(item.result_summary));
  let skippedDone = 0;
  if (skipped.length) {
    const claimedSkip = await claimBatchResidue(jobId, 'authoritative_ai_fallback', skipped.slice(0, RESIDUE_CLAIM_MAX));
    for (const item of claimedSkip) {
      await writeBatchOutcome(jobId, 'authoritative_ai_fallback', item.id, 'no_data', POS_UNCONFIRMED_SKIPPED);
      skippedDone++;
    }
  }
  const notGrey = items.filter((item) => !isPosUnconfirmedItem(item.result_summary));
  // C-1123-34: one AI pass per card per analysis (see settleSameCardItems)
  const same = await settleSameCardItems(jobId, 'authoritative_ai_fallback', notGrey);
  skippedDone += same.twinsDone;
  const aiItems = same.primary;
  if (aiItems.length === 0) {
    return buildResult(items.length, { successful: skippedDone, failed: 0, retryable: 0, permanent: 0, errors: [] },
      count, offset, limit);
  }

  // ФИКС: было по одному через runChunked — теперь один вызов с массивом
  // lexeme_ids, ai-enrichment-worker сам батчит вызовы к Gemini внутри.
  const stats = await runAggregateResidue({jobId,chain:'authoritative_ai_fallback',items:aiItems,
    identity:(item)=>item.lexeme_id as string,
    invoke:(selected,lastAttempt)=>callWorkerJson('ai-enrichment-worker',{
      final_attempt_ids:lastAttempt,
      // D10 26.10.2026 (agreed): audit rewrites earlier AI translations/examples
      lexeme_ids:selected.map((item)=>item.lexeme_id),job_id:jobId,dry_run:false,audit_rewrite_ai:true,
      // C-1201-05: the same 40 s budget as expressions; word calls had p95 17-19 s against the old 20 s default, and a
      // call cut at 20 s was recorded as failed although the worker could still write the card (fremst, 087f2713)
      usage_contexts:usageContextsOf(selected,'lexeme_id')}, AI_WORD_CALL_TIMEOUT_MS)});
  stats.successful += skippedDone;
  // C-1215-02: words keep their verdicts too; the ones of items with a final outcome are closed (as for expressions)
  const { error: reconcileError } = await supabase.rpc('d10_ai_review_continuation_reconcile_v1', { p_job_id: jobId });
  if (reconcileError) console.error('job-enrichment-batch-worker: continuation reconcile failed', safeStringify(reconcileError));

  return buildResult(items.length, stats, count, offset, limit);
}

// ----------------------------------------------------------------------------
// D10 13.11.2026 (C-1113-23, agreed): chain 12 — AI translation of Norwegian Lexin examples without a Ukrainian
// pair (lexin-example-translation-worker: OpenAI translates, Gemini reviews, packages of 10). Words of the page
// (one call per page, cards deduplicated); a card without such examples is done at once (no AI call).
const LEXIN_EXAMPLE_TRANSLATION_TIMEOUT_MS = 40000;
export async function enqueueLexinExampleTranslation(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  const { data: promotedItems, error, count } = await supabase
    .from('lexeme_processing_items')
    .select('id, lexeme_id, normalized_lemma, surface_form, match_type, result_summary', { count: 'exact' })
    .eq('job_id', jobId)
    .eq('current_stage', 'semantic_audit')
    .not('lexeme_id', 'is', null)
    .eq('match_type', 'token')
    .order('id', { ascending: true })
    .range(offset, offset + limit - 1);

  if (error) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_items', error: safeStringify(error) }] };

  const items = (promotedItems ?? []).filter((item) => item.lexeme_id);
  if (items.length === 0) {
    const hasMore = (count ?? 0) > offset + limit;
    return { ...EMPTY_RESULT, has_more: hasMore, next_offset: hasMore ? offset + limit : null, total: count ?? null };
  }

  // C-1217-11 (D118): the cards whose Lexin sentences were refused in this job get an AI example for the card's translation - the
  // ordinary word step, which finds the translations of this job and is asked for the example only. Lexin still goes first. A
  // card without a confirmed part of speech has no AI path (C-1123-30): its refusal stays the final outcome.
  const refused = await refusedLexinExampleCards(jobId, items);
  const fallback = items.filter((item) => refused.has(String(item.lexeme_id)) && !isPosUnconfirmedItem(item.result_summary));
  const lexin = items.filter((item) => !fallback.includes(item));
  const parts = await Promise.all([
    ...(lexin.length ? [runAggregateResidue<any>({jobId,chain:'lexin_example_translation',items:lexin,
      identity:(item: any)=>item.lexeme_id as string,
      invoke:(selected: any[])=>callWorkerJson('lexin-example-translation-worker',{
        lexeme_ids:[...new Set(selected.map((item: any)=>item.lexeme_id as string))],job_id:jobId,dry_run:false},
        LEXIN_EXAMPLE_TRANSLATION_TIMEOUT_MS)})] : []),
    ...(fallback.length ? [runAggregateResidue<any>({jobId,chain:'lexin_example_translation',items:fallback,
      identity:(item: any)=>item.lexeme_id as string,
      invoke:(selected: any[],lastAttempt: string[])=>callWorkerJson('ai-enrichment-worker',{
        final_attempt_ids:lastAttempt,lexeme_ids:[...new Set(selected.map((item: any)=>item.lexeme_id as string))],
        job_id:jobId,dry_run:false,audit_rewrite_ai:true,usage_contexts:usageContextsOf(selected,'lexeme_id')}, AI_WORD_CALL_TIMEOUT_MS)})] : []),
  ]);
  const stats = parts.reduce((sum, s) => ({ successful: sum.successful + s.successful, failed: sum.failed + s.failed,
    retryable: sum.retryable + s.retryable, permanent: sum.permanent + s.permanent, errors: [...sum.errors, ...s.errors],
    residueWaiting: sum.residueWaiting + s.residueWaiting, residueFailed: sum.residueFailed + s.residueFailed }));

  return buildResult(items.length, stats, count, offset, limit);
}
// a read error = none: the Lexin worker is asked again, finds its own refusals and pays nothing
async function refusedLexinExampleCards(jobId: string, items: any[]): Promise<Set<string>> {
  const { data, error } = await supabase.from('entity_examples').select('lexeme_id, translation_uk, enrichment_evidence')
    .in('lexeme_id', [...new Set(items.map((item) => String(item.lexeme_id)))]).eq('source', 'lexin').eq('language_code', 'nb');
  if (error) { console.warn('job-enrichment-batch-worker: refused Lexin examples unknown', safeStringify(error)); return new Set(); }
  const rows = (data ?? []) as any[];
  const translated = new Set(rows.filter((r) => r.translation_uk && r.enrichment_evidence?.ai_translation?.job_id === jobId).map((r) => String(r.lexeme_id)));
  // C-1217-12: card_refused = the Lexin step has a refusal for EVERY candidate sentence of the card
  return new Set(rows.filter((r) => r.enrichment_evidence?.ai_translation_rejected?.job_id === jobId &&
    r.enrichment_evidence.ai_translation_rejected.card_refused === true).map((r) => String(r.lexeme_id)).filter((id) => !translated.has(id)));
}

// ----------------------------------------------------------------------------
// Translation reorder (AI-упорядочивание видових пар внутри одного смысла)
//
// Job-scoped, по образцу forms: собирает lexeme_id текущей страницы
// (match_type='token', current_stage='semantic_audit'), передаёт одним
// batch-вызовом в translation-aspect-reorder-worker. Воркер сам находит
// multi-variant группы (>1 перевода на source_entry_id) и переставляет
// базову форму первой через Gemini — одиночные варианты помечает без
// AI-вызова, дорого не выходит даже в маленьком батче.
//
// C-1216-18 (D113): идёт ДО цепочек ИИ (только строки Lexin): основной перевод
// карточки должен быть окончательным до выбора и проверки примера. По-прежнему ДО
// translation_canonicalization и read-модель (они читают translation_rank
// для выбора основного перевода — если запустить
// её раньше, canonicalization зафиксирует ещё неправильный порядок).
//
// ФИКС (20.08.2026): было постранично (offset/limit из аргументов функции,
// как у остальных enqueue*) — теперь offset/limit здесь ИГНОРИРУЮТСЯ
// (оставлены в сигнатуре только ради единообразия вызова из switch ниже).
// Цепочка забирает ВСЕ lexeme_id job'а разом за один шаг, has_more всегда
// false — см. подробный комментарий в шапке файла (ФИКС 20.08.2026).
//
// ФИКС (20.08.2026, второй): next_offset теперь = rawItems.length (было
// null) — иначе pipeline-supervisor записывает enrichment_offsets
// ['translation_reorder'] как 0 даже после полной обработки, и
// done_count в get_job_chain_progress навсегда показывает 0 для этой
// цепочки. См. подробный комментарий в шапке файла.
// ----------------------------------------------------------------------------
async function enqueueTranslationReorderEnrichment(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  // C-1206-06: ALL token words of the job by key (was one request without pages: cut at 1000 rows, the words above it
  // never got a residue entry and the chain counted as complete). A read error is a retryable failure, never "done".
  let promotedItems: any[];
  try {
    promotedItems = await readAllByKey((after, size) => {
      let q = supabase.from('lexeme_processing_items')
        .select('id, lexeme_id, match_type')
        .eq('job_id', jobId).eq('current_stage', 'semantic_audit')
        .not('lexeme_id', 'is', null).eq('match_type', 'token')
        .order('id', { ascending: true }).limit(size);
      if (after) q = q.gt('id', after);
      return q;
    }, (r: any) => r.id);
  } catch (error) {
    return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_items', error: safeStringify(error instanceof Error ? error.message : error) }] };
  }

  const rawItems = (promotedItems ?? []).filter((item) => item.lexeme_id);
  const items=[...new Map(rawItems.map((item:any)=>[item.lexeme_id,item])).values()] as any[];

  if (items.length === 0) {
    return { ...EMPTY_RESULT, total: 0 };
  }

  const stats=await runAggregateResidue({jobId,chain:'translation_reorder',items,
    identity:(item:any)=>item.lexeme_id,
    invoke:(selected:any[])=>callWorkerJson('translation-aspect-reorder-worker',
      {lexemeIds:selected.map((item)=>item.lexeme_id),dryRun:false},60000)});

  return {
    processed: rawItems.length,
    successful: stats.successful,
    failed: stats.failed,
    retryable: stats.retryable,
    permanent: stats.permanent,
    has_more: false,
    next_offset: rawItems.length,
    total: rawItems.length,
    errors: stats.errors.length ? stats.errors : undefined,
    residue_waiting: stats.residueWaiting,
    residue_failed: stats.residueFailed,
  };
}

// ----------------------------------------------------------------------------
// Translation canonicalization (entity_translations)
//
// C-1216-18 (D113): запускается ПОСЛЕ translation_reorder и ДО цепочек ИИ.
// Она не ходит в Lexin повторно. На вход получает только lexeme_id текущего
// job и канонизирует уже записанные Lexin primary-переводы. Результат остаётся
// в entity_translations — единственном контуре хранения переводов.
// ----------------------------------------------------------------------------
async function enqueueTranslationCanonicalization(
  jobId: string,
  offset: number,
  limit: number,
): Promise<ChainResult> {
  const { data: promotedItems, error, count } = await supabase
    .from('lexeme_processing_items')
    .select('id, lexeme_id, match_type', { count: 'exact' })
    .eq('job_id', jobId)
    .eq('current_stage', 'semantic_audit')
    .not('lexeme_id', 'is', null)
    .eq('match_type', 'token')
    .order('id', { ascending: true })
    .range(offset, offset + limit - 1);

  if (error) {
    return {
      ...EMPTY_RESULT,
      failed: 1,
      retryable: 1,
      errors: [{
        stage: 'load_translation_canonicalization_items',
        error: safeStringify(error),
      }],
    };
  }

  const rawItems = (promotedItems ?? []).filter((item) => item.lexeme_id);
  const items=[...new Map(rawItems.map((item:any)=>[item.lexeme_id,item])).values()] as any[];

  const hasMore = (count ?? 0) > offset + limit;
  const nextOffset = hasMore ? offset + limit : null;

  if (items.length === 0) {
    return {
      ...EMPTY_RESULT,
      processed: rawItems.length,
      has_more: hasMore,
      next_offset: nextOffset,
      total: count ?? null,
    };
  }

  // ФИКС (precheck, 11.07.2026): лёгкая проверка перед вызовом
  // translation-canonicalization-worker — есть ли среди lexemeIds вообще
  // хоть одна Lexin primary-строка с canonical_translation IS NULL. Это
  // ЗЕРКАЛО собственного фильтра воркера (source='lexin', translation_type
  // in (primary, expression_primary), translation_rank=1,
  // canonical_translation IS NULL — см. findCanonCandidates). Если таких
  // строк нет вообще — воркер гарантированно вернёт "nothing to
  // canonicalize", и сам HTTP-вызов можно не делать. На большом refresh
  // это убирает тысячи пустых вызовов.
  //
  const stats=await runAggregateResidue({jobId,chain:'translation_canonicalization',items,
    identity:(item:any)=>item.lexeme_id,
    invoke:async(selected:any[])=>{
      const lexemeIds=selected.map((item)=>item.lexeme_id);
      // D10 15.10.2026 (agreed: audit rewrites everything): the canonical
      // choice of the job's words is made again (force), so values left from
      // earlier iterations are replaced. The Lexin text itself is not changed;
      // AI is used only when two or more candidates remain after dedup.
      // The precheck now only skips words with no Lexin/AI primary row at all.
      const {data:candidates,error:checkError}=await supabase.from('entity_translations')
        .select('lexeme_id').in('lexeme_id',lexemeIds).eq('source','lexin')   // C-1216-18: AI rows keep their approved text
        .in('translation_type',['primary','expression_primary']).eq('translation_rank',1)
        .limit(1);
      if(checkError)return {ok:false,status:0,data:{error:safeStringify(checkError),stage:'canonicalization_precheck'}};
      if(!(candidates?.length??0))return {ok:true,status:200,data:{ok:true,nothing_missing:true}};
      // up to 20 words per page now (supervisor): Gemini calls of 10 each
      return callWorkerJson('translation-canonicalization-worker',{
        lexeme_ids:lexemeIds,force_recanonicalize:true,dry_run:false},40000);
    }});
  return {...buildResult(items.length,stats,count,offset,limit),has_more:hasMore,
    next_offset:nextOffset,total:count??null};
}

// ----------------------------------------------------------------------------
// Forms enrichment (verb/noun/adjective inflections)
//
// Job-scoped: собирает lexeme_id текущего job'а (та же выборка items, что
// у authoritative/ai_fallback — match_type='token', current_stage=
// 'semantic_audit'), фильтрует по pos in (verb, noun, adjective) — только
// такие POS вообще имеют парадигмы форм — и передаёт их одним батч-вызовом
// в authoritative V2 worker через body.lexemeIds (job-scoped режим этого
// воркера, см. его index.ts). Та же схема, что у ai_fallback-цепочек:
// один HTTP-вызов с массивом id вместо runChunked по одному.
// ----------------------------------------------------------------------------
async function enqueueFormsEnrichment(jobId: string, offset: number, limit: number): Promise<ChainResult> {
  const { data: promotedItems, error, count } = await supabase
    .from('lexeme_processing_items')
    .select('id, lexeme_id, normalized_lemma, surface_form, match_type, result_summary', { count: 'exact' })
    .eq('job_id', jobId)
    .eq('current_stage', 'semantic_audit')
    .not('lexeme_id', 'is', null)
    .eq('match_type', 'token')
    .order('id', { ascending: true })
    .range(offset, offset + limit - 1);

  if (error) return { ...EMPTY_RESULT, failed: 1, retryable: 1, errors: [{ stage: 'load_items', error: safeStringify(error) }] };

  const rawItems = (promotedItems ?? []).filter((item) => item.lexeme_id);
  const lexemeIds = rawItems.map((item) => item.lexeme_id as string);

  if (lexemeIds.length === 0) {
    const hasMore = (count ?? 0) > offset + limit;
    return { ...EMPTY_RESULT, has_more: hasMore, next_offset: hasMore ? offset + limit : null, total: count ?? null };
  }

  // The authoritative V2 producer is the only forms producer. Determiners are
  // source-backed too, so they remain eligible alongside verbs, nouns and
  // adjectives.
  const { data: posRows, error: posError } = await supabase.from('lexemes').select('id, pos').in('id', lexemeIds);
  if (posError) return { ...EMPTY_RESULT, failed: 1, retryable: 1,
    errors: [{ stage: 'load_forms_pos', error: safeStringify(posError) }] };
  const eligibleIds = (posRows ?? [])
    .filter((r) => ['verb', 'noun', 'adjective', 'determiner'].includes(r.pos))
    .map((r) => r.id as string);
  const eligibleSet=new Set(eligibleIds);
  const items=[...new Map(rawItems.filter((item:any)=>eligibleSet.has(item.lexeme_id))
    .map((item:any)=>[item.lexeme_id,item])).values()] as any[];
  // C-1207-05 (decided 07.12.2026): every item of the forms set ends with its own outcome. A part of speech without forms
  // in this chain (adverb, preposition, conjunction, pronoun ...) -> no_data forms_not_applicable_pos; a second item of the
  // same card -> done same_card_other_item. Before: no journal row at all (query 1031: 17 items in 12 jobs).
  const primaryIds=new Set(items.map((item:any)=>item.id));
  const posOf=new Map((posRows ?? []).map((r:any)=>[String(r.id),r.pos ?? null]));
  const notApplicable=rawItems.filter((item:any)=>!eligibleSet.has(item.lexeme_id));
  for(const item of await claimBatchResidue(jobId,'forms',notApplicable as any[])){
    await writeBatchOutcome(jobId,'forms',item.id,'no_data','forms_not_applicable_pos',
      {pos:posOf.get(String((item as any).lexeme_id)) ?? null});
  }
  const sameCard=rawItems.filter((item:any)=>eligibleSet.has(item.lexeme_id)&&!primaryIds.has(item.id));
  for(const item of await claimBatchResidue(jobId,'forms',sameCard as any[])){
    const primary=items.find((p:any)=>p.lexeme_id===(item as any).lexeme_id);
    await writeBatchOutcome(jobId,'forms',item.id,'done',SAME_CARD_OTHER_ITEM,{primary_item_id:primary?.id ?? null});
  }

  if (eligibleIds.length === 0) {
    const hasMore = (count ?? 0) > offset + limit;
    return { ...EMPTY_RESULT, processed: rawItems.length, has_more: hasMore, next_offset: hasMore ? offset + limit : null, total: count ?? null };
  }

  let lastResult:WorkerResult={ok:true,status:200,data:{results:[]}};
  let compoundResult:Record<string,unknown>|undefined;
  const stats=await runAggregateResidue({jobId,chain:'forms',items,
    identity:(item:any)=>item.lexeme_id,
    invoke:async(selected:any[])=>{
      lastResult=await callWorkerJson('forms-enrichment-v2-worker',{
        lexemeIds:selected.map((item)=>item.lexeme_id),persist:true});
      compoundResult=await runCompoundStep(selected.map((item)=>item.lexeme_id),lastResult);
      return lastResult;
    }});
  const rows = Array.isArray(lastResult.data?.results) ? lastResult.data.results : [];
  const failedRows = rows.filter((row: any) => row?.persisted !== true);
  const persistedCount = rows.length - failedRows.length;
  const failedLexemeIds = failedRows
    .map((row: any) => row?.lexemeId)
    .filter((value: unknown): value is string => typeof value === 'string');
  const chainResult = buildResult(items.length, stats, count, offset, limit);
  // D10 15.10.2026: after the forms of a page, the "article -> card" aliases of
  // new homograph cards exist; expressions of this job still without a family
  // card are bound again by the same binding function. An addition: a failure
  // is only reported and never changes the forms outcome.
  let familyRebind: Record<string, unknown> | undefined;
  try {
    const { data: rebind, error: rebindError } = await supabase.rpc(
      'd10_rebind_job_expression_roots_v1', { p_job_id: jobId });
    familyRebind = rebindError ? { ok: false, error: safeStringify(rebindError).slice(0, 300) } : { ok: true, ...(rebind ?? {}) };
  } catch (e) { throwIfSourceDeferred();
    familyRebind = { ok: false, error: safeStringify(e).slice(0, 300) };
  }
  return {
    ...chainResult,
    ...(familyRebind ? { family_rebind_v1: familyRebind } : {}),
    forms_v2: {
      persisted: rows.length > 0 && persistedCount === rows.length,
      persisted_count: persistedCount,
      failed_lexeme_ids: failedLexemeIds,
      status: lastResult.status,
      processed: Number(lastResult.data?.processed ?? 0),
      failed: Number(lastResult.data?.failed ?? failedRows.length),
      error: lastResult.ok
        ? undefined
        : safeStringify(lastResult.data?.error ?? 'V2 forms failed').slice(0, 500),
    },
    ...(compoundResult ? { compound_v1: compoundResult } : {}),
  };
}

// D10 15.10.2026 (agreed): compound words, an addition after the forms of a
// page. Never changes the forms outcome of an item: a failure here is only
// reported in compound_v1 and repeated by the next audit.
//   1. NAOB candidates of these words -> compound-candidate-promoter
//      (mode "only these words"): coloring of words with their own article.
//   2. Words for which Ordbøkene answered "no article" ->
//      compound-head-forms-worker: dictionary split + forms by the head.
async function runCompoundStep(lexemeIds:string[],formsResult:WorkerResult):Promise<Record<string,unknown>>{
  const out:Record<string,unknown>={};
  const ids=[...new Set(lexemeIds.filter(Boolean))];
  try{
    // dry_run:true is a safety net only: a promoter deployed without the
    // "only these words" mode would otherwise run its global queue for real.
    // The new mode ignores dry_run.
    const promoted=await callWorkerJson('compound-candidate-promoter',{lexeme_ids:ids,dry_run:true},20000);
    if(promoted.data?.mode!=='lexemes')throw new Error('compound-candidate-promoter without lexeme mode (deploy it)');
    out.promoter={ok:promoted.ok,status:promoted.status,promoted:promoted.data?.promoted??0,
      needs_review:promoted.data?.needs_review??0,failed:promoted.data?.failed??0,
      error:promoted.ok?undefined:safeStringify(promoted.data?.error??promoted.data).slice(0,300)};
  }catch(e){ throwIfSourceDeferred();out.promoter={ok:false,error:safeStringify(e).slice(0,300)};}
  const rows=Array.isArray(formsResult.data?.results)?formsResult.data.results:[];
  const noArticle=[...new Set(rows.filter((row:any)=>row?.persisted!==true&&
      (row?.status==='not_found'||row?.articleProjection?.status==='no_source_article'))
    .map((row:any)=>row?.lexemeId).filter((id:unknown):id is string=>typeof id==='string'&&ids.includes(id)))];
  if(noArticle.length){
    try{
      const head=await callWorkerJson('compound-head-forms-worker',{lexemeIds:noArticle},30000);
      out.head_forms={ok:head.ok,status:head.status,
        results:(Array.isArray(head.data?.results)?head.data.results:[]).map((r:any)=>({
          lexemeId:r?.lexemeId,lemma:r?.lemma,status:r?.status})),
        error:head.ok?undefined:safeStringify(head.data?.error??'').slice(0,300)};
    }catch(e){ throwIfSourceDeferred();out.head_forms={ok:false,error:safeStringify(e).slice(0,300)};}
    // D10 16.10.2026 (agreed): a noun still without forms (no Ordbøkene
    // article, no compound head) -> the forms NAOB lists in its article
    // (naob-forms-worker, separate table). Same rule: an addition, reported
    // in compound_v1.naob_forms, never changes the forms outcome.
    try{
      const naob=await callWorkerJson('naob-forms-worker',{lexemeIds:noArticle},50000);
      out.naob_forms={ok:naob.ok,status:naob.status,
        results:(Array.isArray(naob.data?.results)?naob.data.results:[]).map((r:any)=>({
          lexemeId:r?.lexemeId,lemma:r?.lemma,status:r?.status})),
        error:naob.ok?undefined:safeStringify(naob.data?.error??'').slice(0,300)};
    }catch(e){ throwIfSourceDeferred();out.naob_forms={ok:false,error:safeStringify(e).slice(0,300)};}
  }
  return out;
}

// ----------------------------------------------------------------------------
// 360° neighborhood enrichment (то же упрощение семантики BFS, что и раньше)
// ----------------------------------------------------------------------------
const NEIGHBORS_PER_LEXEME = 15;

async function discoverMeaningExtensions(lexemeIds: string[]): Promise<string[]> {
  if (!lexemeIds.length) return [];

  const discovered = new Set<string>();

  const { data: lexemeRows } = await supabase.from('lexemes').select('id, lemma').in('id', lexemeIds);
  const lemmas = (lexemeRows ?? []).map((l) => l.lemma).filter(Boolean);

  if (lemmas.length > 0) {
    const { data: expressions } = await supabase
      .from('expression_catalog')
      .select('lexeme_id')
      .in('root_lemma', lemmas)
      .not('lexeme_id', 'is', null)
      .limit(lexemeIds.length * NEIGHBORS_PER_LEXEME);

    for (const expr of expressions ?? []) {
      if (expr.lexeme_id) discovered.add(expr.lexeme_id);
    }
  }

  const { data: asr } = await supabase
    .from('authoritative_semantic_relations')
    .select('target_entity_id')
    .in('source_entity_id', lexemeIds)
    .not('target_entity_id', 'is', null)
    .in('status', ['candidate', 'trusted'])
    .limit(lexemeIds.length * NEIGHBORS_PER_LEXEME);

  for (const rel of asr ?? []) {
    if (rel.target_entity_id) discovered.add(rel.target_entity_id);
  }

  for (const id of lexemeIds) discovered.delete(id);

  return [...discovered];
}

async function getFrontierForDepth(jobId: string, depth: number): Promise<string[]> {
  const { data: promotedItems } = await supabase
    .from('lexeme_processing_items')
    .select('lexeme_id')
    .eq('job_id', jobId)
    .not('lexeme_id', 'is', null)
    .eq('match_type', 'token');

  const depth1Frontier = [...new Set((promotedItems ?? []).map((i) => i.lexeme_id).filter(Boolean) as string[])];

  if (depth <= 1) return depth1Frontier;

  const depth1Neighbors = await discoverMeaningExtensions(depth1Frontier);
  if (!depth1Neighbors.length) return [];

  const { data: enriched } = await supabase
    .from('entity_translations')
    .select('lexeme_id')
    .in('lexeme_id', depth1Neighbors)
    .eq('source', 'lexin');

  return [...new Set((enriched ?? []).map((e) => e.lexeme_id).filter(Boolean) as string[])];
}

async function enqueueNeighborhoodEnrichment(jobId: string, depth: number, offset: number, limit: number): Promise<ChainResult & { depth: number }> {
  const frontier = await getFrontierForDepth(jobId, depth);
  if (!frontier.length) return { ...EMPTY_RESULT, depth };

  const allNeighbors = await discoverMeaningExtensions(frontier);
  if (!allNeighbors.length) return { ...EMPTY_RESULT, depth };

  // In audit mode, an existing translation is not proof of fresh evidence.
  const toEnrich = allNeighbors;
  const pageIds = toEnrich.slice(offset, offset + limit);

  if (!pageIds.length) return { ...EMPTY_RESULT, total: toEnrich.length, depth };

  const { data: targetLexemes } = await supabase.from('lexemes').select('id, lemma').in('id', pageIds);
  const items = (targetLexemes ?? []).filter((t) => t.id && t.lemma);

  const stats = await runChunked(items, CONCURRENCY, async (target) => {
    const authoritative = await callWorkerJson('authoritative-enrichment-pipeline-worker', {
      item_type: 'lexeme', lemma: target.lemma, lexeme_id: target.id, force_refresh: true,
    });
    if (!authoritative.ok) return authoritative;
    return callWorkerJson('ai-enrichment-worker', { lexeme_id: target.id, dry_run: false, limit: 1 });
  });

  const hasMore = offset + limit < toEnrich.length;

  return {
    processed: items.length,
    successful: stats.successful,
    failed: stats.failed,
    retryable: stats.retryable,
    permanent: stats.permanent,
    has_more: hasMore,
    next_offset: hasMore ? offset + limit : null,
    total: toEnrich.length,
    errors: stats.errors.length ? stats.errors : undefined,
    depth,
  };
}

// ----------------------------------------------------------------------------
// HTTP entrypoint
// ----------------------------------------------------------------------------
// ФИКС (20.08.2026): 'translation_reorder' добавлена — раньше отсутствовала
// здесь, из-за чего enqueueTranslationReorderEnrichment была недостижима
// через этот воркер целиком (см. шапку файла, ФИКС 20.08.2026).
const VALID_CHAINS = [
  'ordbokene', 'naob', 'naob_synonyms', 'lexeme_translation', 'expression_translation', 'expression_ai_fallback',
  'authoritative', 'authoritative_ai_fallback', 'translation_reorder', 'translation_canonicalization',
  'neighborhood', 'forms', 'lexin_example_translation',
] as const;

type Chain = (typeof VALID_CHAINS)[number];

serve(sourceHandler(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  try {
    const body = await req.json().catch(() => ({}));

    const jobId = String(body.job_id ?? '').trim();
    if (!jobId) return jsonResponse({ ok: false, error: 'job_id is required' }, 400);

    const chain = body.chain as Chain;
    if (!VALID_CHAINS.includes(chain)) {
      return jsonResponse({ ok: false, error: `chain must be one of: ${VALID_CHAINS.join(', ')}` }, 400);
    }

    // D10 12.11.2026 (tempo): expression_ai_fallback pages up to 15 (three parallel
    // AI calls of 5); every other chain keeps 8. One shared definition with the
    // supervisor (enrichmentWorkerPageLimit).
    const limit = enrichmentWorkerPageLimit(chain, Number(body.limit ?? DEFAULT_BATCH_LIMIT));
    const offset = Math.max(Number(body.offset ?? 0), 0);
    const depth = Math.min(Math.max(Number(body.depth ?? 1), 1), 2);

    let result: ChainResult & { depth?: number };

    switch (chain) {
      case 'ordbokene': result = await enqueueOrdbokeneEnrichment(jobId, offset, limit); break;
      case 'naob': result = await enqueueNaobEnrichment(jobId, offset, limit); break;
      case 'naob_synonyms': result = await enqueueNaobSynonymsEnrichment(jobId, offset, limit); break;
      case 'lexeme_translation': result = await enqueueLexemeTranslationEnrichment(jobId, offset, limit); break;
      case 'expression_translation': result = await enqueueExpressionTranslationEnrichment(jobId, offset, limit); break;
      case 'expression_ai_fallback': result = await enqueueExpressionAiFallbackEnrichment(jobId, offset, limit, continuationWindowOf(body.continuation_window_ms)); break;
      case 'authoritative': result = await enqueueAuthoritativeEnrichment(jobId, offset, limit); break;
      case 'authoritative_ai_fallback': result = await enqueueAiFallbackEnrichment(jobId, offset, limit); break;
      case 'translation_reorder': result = await enqueueTranslationReorderEnrichment(jobId, offset, limit); break;
      case 'translation_canonicalization': result = await enqueueTranslationCanonicalization(jobId, offset, limit); break;
      case 'forms': result = await enqueueFormsEnrichment(jobId, offset, limit); break;
      case 'neighborhood': result = await enqueueNeighborhoodEnrichment(jobId, depth, offset, limit); break;
      case 'lexin_example_translation': result = await enqueueLexinExampleTranslation(jobId, offset, limit); break;
    }

    return jsonResponse({ ok: result.failed === 0, job_id: jobId, chain, offset, limit, ...result });
  } catch (err) { throwIfSourceDeferred();
    return jsonResponse(
      { ok: false, stage: 'unhandled_exception', error: safeStringify(err), stack: err instanceof Error ? err.stack : null },
      500,
    );
  }
}));
