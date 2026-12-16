import { sealStage2Synonyms } from '../_shared/stage2-synonym-scope.ts';
import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { AsyncLocalStorage } from 'node:async_hooks';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  buildCompletionEnforcementFailureSummary,
  COMPLETION_ENFORCEMENT_CANARY_JOB_IDS_ENV,
  COMPLETION_ENFORCEMENT_MODE_ENV,
  COMPLETION_ENFORCEMENT_SUMMARY_FIELD,
  resolveCompletionEnforcementRollout,
  type CompletionEnforcementRollout,
  type CompletionEnforcementSummary,
} from '../_shared/completion-contract/v1/enforcement.ts';
import { chainCoverageStep, enrichmentPageStep, enrichmentWorkerPageLimit, evaluateEnrichmentPage } from '../_shared/d10-enrichment-page-contract.ts';
import { isFunctionWordItem, isGateReviewItem, isSurfaceProbeItem } from '../_shared/d10-review-decisions.ts';
// D10 27.10.2026 (agreed, speed): several steps per tick
import { continueAfterStep, waitInsideTickMs } from '../_shared/d10-supervisor-tick.ts';
// C-1204-02: infrastructure failures wait instead of burning attempts and skipping work
import { clearInfraWait, INFRA_WAIT_LIMIT_MS, INFRA_WAIT_SINCE_KEY, INFRA_WAIT_STEP_KEY, INFRA_WAIT_UNTIL_KEY,
  isInfraFailure, isInfraText, planInfraWait } from '../_shared/d10-supervisor-infra-wait.ts';
import { familyReportFlags } from '../_shared/d10-supervisor-report-flags.ts';
// C-1206-06: complete reads of a big job (pages by key, ID lists in chunks)
import { readAllByKey, readAllIn } from '../_shared/paged-read.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const COMPLETION_ENFORCEMENT_MODE = Deno.env.get(
  COMPLETION_ENFORCEMENT_MODE_ENV,
);
const COMPLETION_ENFORCEMENT_CANARY_JOB_IDS = Deno.env.get(
  COMPLETION_ENFORCEMENT_CANARY_JOB_IDS_ENV,
);

const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const MAX_JOBS_PER_TICK = 3;
// C-1204-02 (agreed 04.12.2026): analysis jobs form a queue in creation order (get_active_pipeline_jobs).
// Only this many jobs are active at once; the others wait. A job that waits for the infrastructure keeps its
// place, so the jobs behind it wait too and add no load. Parallel work inside a job is unchanged.
const MAX_ACTIVE_ANALYSIS_JOBS = 1;
// C-1207-18: one stale time for every way of claiming the job (cron, kick, manual): longer than the longest step (the
// long continuation step is up to LONG_STEP_TIMEOUT_MS); the lock has an owner token (see the migration)
const LOCK_STALE_SECONDS = 120;
const WORKER_TIMEOUT_MS = 45000;
const BATCH_LIMIT = 3;

// D10 27.10.2026 (agreed, speed): the timeline of job 8ae6d6f2 (bar, 26 items)
// showed 81 ticks in 80 minutes: ONE step per job per tick (cron: every
// minute), the rest of the minute idle. Now a tick repeats the steps of a job
// while the tick is young: a new step starts only within STEP_START_BUDGET_MS
// of the tick start (a step itself may take up to WORKER_TIMEOUT_MS), at most
// MAX_STEPS_PER_TICK, and only after a step that succeeded and is not waiting
// (retry cooldown, lock of another run, terminal stage). The jobs of a tick
// run in parallel, each under its own lock, renewed before every step. The
// AI calls and dictionary requests per job are exactly the same as before:
// only the waiting between steps is removed.
// D10 27.10.2026 (agreed after the step log of job 5c260c10): 25 s -> 40 s.
// Every tick of that job stopped on the budget after ~25 s of work, the rest
// of the minute was idle. A step started at 40 s ends within the 45 s worker
// timeout; the lock is renewed before every step, the cron call waits 120 s.
const STEP_START_BUDGET_MS = 40000;
// C-1207-18 (decided 09.12.2026, queries 1084 / 1085: model time of a high review up to 43 s, ~8 ms per reasoning token):
// the continuation of a risky review runs as its own LONG step - the review window is 60 s (a limit of waiting, a fast
// answer goes on at once). Chain of limits: review window 60 s + preparation <= 5 s + write margin 4 s = the call to
// ai-enrichment-worker 70 s; the batch worker waits 75 s; this step 80 s. Such a step starts only when the rest of the
// tick (the cron / kick call waits 120 s) is at least the step plus a margin. The other steps keep their 45 s.
const TICK_CALL_LIMIT_MS = 120000;
const LONG_STEP_TIMEOUT_MS = 80000;
const LONG_STEP_SAFETY_MS = 10000;
const CONTINUATION_WINDOW_MS = 60000;
/** C-1207-18: the page answer of a long step leaves items for the ordinary step (they wait for it, not for a retry) */
export function longStepContinues(data: unknown): boolean {
  const skipped = Number((data as any)?.long_step?.skipped_waiting);
  return Number.isFinite(skipped) && skipped > 0;
}
export function longStepAllowed(o: { nowMs: number; tickStartMs: number; stepMs?: number; safetyMs?: number; tickLimitMs?: number }): boolean {
  const left = (o.tickLimitMs ?? TICK_CALL_LIMIT_MS) - (o.nowMs - o.tickStartMs);
  return left >= (o.stepMs ?? LONG_STEP_TIMEOUT_MS) + (o.safetyMs ?? LONG_STEP_SAFETY_MS);
}
const MAX_STEPS_PER_TICK = 30;
// D10 12.11.2026 (tempo): when a tick used up its time budget with work left,
// the next tick starts right away (d10_kick_pipeline_supervisor_v1, pg_net from
// the database - not a function -> function call). At most this many immediate
// ticks in a row; then cron (every minute) takes over and starts a new row.
const MAX_KICK_DEPTH = 20;
// Pages of steps that work only in the database: the admission functions
// accept at most 10 (5 before); the completion auditor at most 18 (3 before).
const DB_ADMISSION_PAGE_LIMIT = 10;
// C-1123-09 (agreed 23.11.2026, query 659: auditor p95 48-50 s, 11 steps at the 45 s limit in 3 days): 10 -> 6
const AUDIT_PAGE_LIMIT = 6;

// ДОБАВЛЕНО (05.08.2026): для этих цепочек job-enrichment-batch-worker
// НЕ использует runChunked/CONCURRENCY=3 (как остальные) — весь список
// уходит ОДНИМ HTTP-вызовом в ai-enrichment-worker, который сам батчит до
// BATCH_SIZE=10 в ОДИН запрос к Gemini (см. ai-enrichment-worker/index.ts,
// processCandidatesBatch/callGeminiBatch). Значит больший limit здесь — не
// больше параллельных внешних вызовов (всё ещё один round-trip к Gemini),
// а полнее использование уже поддерживаемой пакетности. Замер на живых
// данных (job a958eced, 05.08.2026): при limit=3 цепочка
// expression_ai_fallback давала ~6.2 items/мин — практически на пределе
// теоретического максимума для BATCH_LIMIT=3 при тике 30с. Подняли до 10,
// совпадает с BATCH_SIZE самого ai-enrichment-worker — тот же один
// Gemini-вызов, но до ~3.3x больше items за тик.
// ФИКС (07.08.2026): поднято 10→20, синхронно с BATCH_SIZE в
// ai-enrichment-worker (оба числа держим вместе — раздельное поднятие
// эффекта не даёт, см. комментарий там).
// ФИКС (20.08.2026): добавлена 'translation_reorder' — та же логика, её
// собственный job-scoped вызов теперь тоже уходит одним HTTP-вызовом с
// массивом lexeme_ids в translation-aspect-reorder-worker (который сам
// эффективно батчит группы по 20 в один Gemini-вызов внутри, см. её
// отдельный файл v2). limit здесь фактически больше не имеет значения для
// этой конкретной цепочки — enqueueTranslationReorderEnrichment теперь
// игнорирует offset/limit и всегда забирает job целиком за один шаг (см.
// её собственный комментарий в job-enrichment-batch-worker) — но
// добавление в AI_FALLBACK_CHAINS оставлено для консистентности и на
// случай, если это поведение когда-нибудь изменится обратно на постраничное.
const AI_FALLBACK_BATCH_LIMIT = 20;
// D10 15.10.2026: 'translation_canonicalization' added. Its worker batches
// Gemini by 10 itself, but received only 3 words per page (BATCH_LIMIT), so
// a job paid one AI round-trip per 3 words. Now up to 20 words per page.
const AI_FALLBACK_CHAINS = new Set(['expression_ai_fallback', 'authoritative_ai_fallback', 'translation_reorder', 'translation_canonicalization']);
// D10 27.10.2026 (agreed after the step log of job 5c260c10): dictionary chains
// that need under 1 s per row (ordbokene 0.9, naob_synonyms 0.9,
// expression_translation 0.4, lexeme_translation 0.8 s/row) get pages of 8
// (= MAX_BATCH_LIMIT of job-enrichment-batch-worker; 3 rows in parallel ->
// about 8-10 s per page, well inside the 45 s worker timeout). naob (2.7 s/row)
// and forms (3 s/row) keep pages of 3. Same requests to the dictionaries,
// fewer steps.
const FAST_DICTIONARY_CHAINS = new Set(['ordbokene', 'naob_synonyms', 'expression_translation', 'lexeme_translation']);
const FAST_DICTIONARY_BATCH_LIMIT = 8;
// D10 12.11.2026 (agreed, tempo 3b): a naob page is ONE call of
// naob-expression-batch-worker (pages shared inside the call, 3 expressions at a
// time). Start with 6 per page, measure the step time, then decide on more.
const NAOB_BATCH_LIMIT = 6;
// C-1113-23: 4 cards per page; the worker sends their examples to AI in packages of 10, in parallel
const LEXIN_EXAMPLE_BATCH_LIMIT = 4;

// ФИКС (20.08.2026, найдено при разборе стоимости): добавлена
// 'translation_reorder' — раньше эта цепочка была полностью реализована
// в job-enrichment-batch-worker, но НИКОГДА не входила в этот список, то
// есть обычный round-robin её никогда не вызывал. Единственный путь, каким
// она реально работала — отдельный глобальный pg_cron (каждые 2 минуты,
// по всей базе, независимо от job'ов), вызывавший translation-aspect-
// reorder-worker напрямую и притом БЕЗ батчинга по группам (Gemini
// вызывался отдельно на каждую multi-variant группу) — измерено 4132
// реальных AI-решения за 05.08-19.08, вероятная главная статья расхода.
// Позиция — МЕЖДУ 'authoritative_ai_fallback' и
// 'translation_canonicalization', как и предписано собственным
// комментарием enqueueTranslationReorderEnrichment в
// job-enrichment-batch-worker (все варианты перевода уже на месте к этому
// моменту, а canonicalization должна видеть УЖЕ переставленный порядок).
// C-1216-18: с 16.12.2026 обе цепочки идут ДО цепочек ИИ, см. ниже.
// Отдельный глобальный cron (id=3 в cron.job) предлагается отключить —
// `SELECT cron.unschedule(3)` — ПОСЛЕ деплоя этой правки, не раньше.
const ENRICHMENT_CHAINS = [
  'ordbokene',
  'naob',
  'naob_synonyms',
  'lexeme_translation',
  'expression_translation',
  'authoritative',
  // C-1216-18 (D113): the Lexin order and canonical text BEFORE the AI chains - the main translation of a card is final when
  // its example is chosen, made and reviewed. Before, the example was made for the raw Lexin order and hidden after it.
  'translation_reorder',
  'translation_canonicalization',
  'expression_ai_fallback',
  'authoritative_ai_fallback',
  'forms',
  // D10 13.11.2026 (C-1113-23, agreed): AI translation of Norwegian Lexin examples without a Ukrainian pair.
  // Appended at the END: the indexes of the chains above (and the state of running jobs) do not move.
  'lexin_example_translation',
] as const;

type Chain = (typeof ENRICHMENT_CHAINS)[number];

// C-1216-18: the saved state holds the INDEX of the chain; a job started under the old order (6 AI expressions, 7 AI words,
// 8 reorder, 9 canonicalization) goes on from the reorder step: none of the four is skipped, finished items are skipped by
// the per-item journal and the AI chains go on from their saved offsets. The order version is kept next to the offsets.
const CHAIN_ORDER_KEY = '__d10_chain_order';
const CHAIN_ORDER = 2;
export function withCurrentChainOrder<T extends { stage: string; enrichment_chain_index: number; enrichment_offsets: Record<string, number> }>(state: T): T {
  if (state.enrichment_offsets[CHAIN_ORDER_KEY] === CHAIN_ORDER) return state;
  const i = state.enrichment_chain_index;
  return { ...state, enrichment_chain_index: i >= 7 && i <= 9 ? 6 : i,
    enrichment_offsets: { ...state.enrichment_offsets, [CHAIN_ORDER_KEY]: CHAIN_ORDER } };
}

// Enrichment state keys. The previous deferred-page / single-item isolation
// keys were removed (plan §2.5); the live snapshot showed no unfinished job
// using them.
const FAILED_PAGE_PREFIX = '__d10_failed_page__';
const NETWORK_RETRY_PREFIX = '__d10_network_retry__';
const AUDIT_RETRY_PREFIX = '__d10_audit_retry__';
const ORCHESTRATOR_RETRY_KEY = '__d10_orchestrator_retry__';
const MAX_NETWORK_PAGE_ATTEMPTS = 3;
const MAX_AUDIT_ATTEMPTS = 3;
const ADMISSION_PAGE_KEY = '__d10_admission_page_v3__';
const ADMISSION_ROOT_KEY = '__d10_admission_root_v3__';
const ADMISSION_COMPLETE_KEY = '__d10_admission_complete_v3__';
// D10 27.10.2026: 5 -> 10 (the admission page functions accept 1..10)
const ADMISSION_PAGE_LIMIT = DB_ADMISSION_PAGE_LIMIT;
const MAX_ORCHESTRATOR_ATTEMPTS = 3;
const MISSING_OFFICIAL_FORMS_PREFIX = '__d10_missing_official_forms__';

// D10 job continuity v1: steps that used to stop the whole job after 3
// failures now record the failure, skip only the affected part and let the
// job continue. The final needs_manual_review report lists every skipped part.
const PROMOTION_STALL_KEY = '__d10_promotion_stall_v1__';
const PROMOTION_FAILED_KEY = '__d10_promotion_failed_items_v1__';
const MAX_PROMOTION_STALLS = 3;
const PROMOTION_PAGE_LIMIT = 3; // = PROMOTION_BATCH_LIMIT in job-orchestrator
const FAMILY_INJECTION_FAILURE_KEY = '__d10_family_injection_failures_v1__';
const FAMILY_INJECTION_SKIPPED_KEY = '__d10_family_injection_skipped_v1__';
const MAX_FAMILY_INJECTION_FAILURES = 3;
const PRE_ADMISSION_SKIPPED_PREFIX = '__d10_pre_admission_skipped_page__';
const SKIPPED_PAGE_PREFIX = '__d10_skipped_page__';
// C-1207-05: passes of a chain made again because its set had items without an outcome at the end of the pages
const COVERAGE_SWEEP_PREFIX = '__d10_coverage_sweep__';
// D10 12.11.2026 (agreed, D10_job_continuity_v2): no step stops the job any more.
// Orchestrator: after its attempts it is retried once in light mode (without
// family and homograph steps); if that fails too, the orchestrator stage is
// skipped and the job continues with what is promoted. Audit steps are skipped
// after their attempts. A job that ran to the end is 'completed' with the list
// of problems (execution_completed in the summary); the report lists every
// skipped step.
const ORCHESTRATOR_LIGHT_KEY = '__d10_orchestrator_light_v2__';
const ORCHESTRATOR_SKIPPED_KEY = '__d10_orchestrator_skipped_v2__';
// C-1201-15: the orchestrator stage was skipped but items wait for promotion -> one more orchestrator round
const ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY = '__d10_orchestrator_reroute_after_skip_v1__';
// C-1204-02 (agreed 04.12.2026): the light mode and the skipped orchestrator stage are no longer set (the keys above
// are only read for older jobs). An infrastructure failure waits (d10-supervisor-infra-wait.ts). When the
// orchestrator cannot finish (permanent error, 3 non-infrastructure failures, or the infrastructure wait limit),
// the stage is marked exhausted, the job goes on with what is promoted and every item that missed the step is
// listed in review_items (HOMOGRAPH_CHECK_NOT_DONE in stage 1, FAMILY_NOT_ADDED_OR_INCOMPLETE in stage 2).
const ORCHESTRATOR_EXHAUSTED_STAGE1_KEY = '__d10_orchestrator_exhausted_stage1_v1__';
const ORCHESTRATOR_EXHAUSTED_STAGE2_KEY = '__d10_orchestrator_exhausted_stage2_v1__';
// C-1204-02: the auditor may send unpromoted items back to the orchestrator at most this many times per job.
const AUDIT_REROUTE_COUNT_KEY = '__d10_audit_reroute_count_v1__';
const MAX_AUDIT_REROUTES = 2;
// C-1207-16: items the completion audit found without a final outcome of their AI chain (summed over the audit pages of
// one pass) and the one reroute of the AI chains per job that takes them through the journal (never a direct heal)
const AI_CHAIN_REQUIRED_KEY = '__d10_ai_chain_required_v1__';
const AI_CHAIN_REROUTE_KEY = '__d10_ai_chain_reroute_v1__';
const AI_CHAINS_FOR_REROUTE = ['expression_ai_fallback', 'authoritative_ai_fallback'] as const;
// D10 14.11.2026 (C-1114-03, decided 13.11 / 14.11): a job runs in TWO stages. Stage 1 — the words and expressions
// of the request and their homonyms (the family step is deferred); stage 2 — family 360 of the stage-1 words
// (Ordbøkene + NAOB, from this analysis' cache) and the synonym targets of the stage-1 items (C-1114-05,
// d10_job_stage2_synonyms_v1), all through the FULL chain, then completion. Stage-2 items create nothing themselves
// (no homonyms, POS clones, family or synonyms: d10_item_stage2_v1). 1 = stage 2 running (absent = stage 1).
const STAGE2_KEY = '__d10_stage2_v1__';
// C-1122-11: the initial stage-2 synonym set is fixed. Unresolved targets wait in Problems for manual processing.
const STAGE2_SCOPE_FROZEN_KEY = '__d10_stage2_synonym_scope_frozen_v1__';
const STAGE2_STARTED_KEY = '__d10_stage2_started_ms_v1__';
const STAGE2_RESOLVER_WAIT_KEY = '__d10_stage2_resolver_wait_v1__';
const STAGE2_RESOLVER_PROGRESS_KEY = '__d10_stage2_resolver_progress_ms_v1__';
const STAGE2_RESOLVER_WAITING_KEY = '__d10_stage2_resolver_waiting_v1__';
const STAGE2_SYNONYMS_RETRY_KEY = '__d10_stage2_synonyms_retry_v1__';
const AUDIT_SKIPPED_PREFIX = '__d10_audit_skipped__';

function keysWithPrefix(offsets: Record<string, number>, prefix: string): string[] {
  return Object.keys(offsets).filter((key) => key.startsWith(prefix))
    .map((key) => key.slice(prefix.length));
}

// Everything the job could not finish, for the final report. Read failures of
// the two lists are reported as such instead of hiding the skipped parts.
async function jobFailureReport(jobId: string, offsets: Record<string, number>) {
  const [enrichment, promotion] = await Promise.all([
    supabase.rpc('d10_job_enrichment_failures_v1', { p_job_id: jobId }),
    supabase.rpc('d10_job_promotion_failures_v1', { p_job_id: jobId }),
  ]);
  const enrichmentItems = Array.isArray(enrichment.data) ? enrichment.data : [];
  const promotionItems = Array.isArray(promotion.data) ? promotion.data : [];
  const failedPageKeys = failedPages(offsets);
  const skippedPages = keysWithPrefix(offsets, SKIPPED_PAGE_PREFIX);
  const skippedAdmissionPages = keysWithPrefix(offsets, PRE_ADMISSION_SKIPPED_PREFIX);
  const familySkipped = offsets[FAMILY_INJECTION_SKIPPED_KEY] === 1;
  const orchestratorLight = offsets[ORCHESTRATOR_LIGHT_KEY] === 1;
  const orchestratorSkipped = offsets[ORCHESTRATOR_SKIPPED_KEY] === 1;
  const stage1Light = offsets.stage1_orchestrator_light_mode === 1;
  const stage1Skipped = offsets.stage1_orchestrator_skipped === 1;
  const stage1Exhausted = offsets[ORCHESTRATOR_EXHAUSTED_STAGE1_KEY] === 1;
  const stage2Exhausted = offsets[ORCHESTRATOR_EXHAUSTED_STAGE2_KEY] === 1;
  const familyFlags = familyReportFlags({ stage2: offsets[STAGE2_KEY] === 1, familySkipped, stage2Exhausted });
  const auditSkipped = keysWithPrefix(offsets, AUDIT_SKIPPED_PREFIX);
  const formsMissing = missingOfficialForms(offsets);
  const summary: Record<string, unknown> = {
    enrichment_failed_items: enrichment.error ? failedPageKeys : enrichmentItems,
    promotion_failed_items: promotionItems,
    enrichment_skipped_pages: skippedPages,
    pre_admission_skipped_pages: skippedAdmissionPages,
    family_injection_skipped: familyFlags.family_injection_skipped,
    stage1_orchestrator_light_mode: stage1Light,
    stage1_orchestrator_skipped: stage1Skipped,
    stage2_family_injection_skipped: familyFlags.stage2_family_injection_skipped,
    stage1_orchestrator_exhausted: stage1Exhausted,
    stage2_orchestrator_exhausted: stage2Exhausted,
    orchestrator_light_mode: orchestratorLight,
    orchestrator_skipped: orchestratorSkipped,
    audit_skipped_steps: auditSkipped,
    forms_missing_official_article_ids: formsMissing,
  };
  if (enrichment.error) summary.enrichment_failures_read_error = safeStringify(enrichment.error);
  if (promotion.error) summary.promotion_failures_read_error = safeStringify(promotion.error);
  const hasFailures = failedPageKeys.length > 0 || enrichmentItems.length > 0 ||
    promotionItems.length > 0 || skippedPages.length > 0 ||
    skippedAdmissionPages.length > 0 || familySkipped ||
    stage1Light || stage1Skipped || orchestratorLight || orchestratorSkipped || stage1Exhausted || stage2Exhausted ||
    auditSkipped.length > 0 || formsMissing.length > 0 ||
    Boolean(enrichment.error) || Boolean(promotion.error);
  const counts = [
    enrichmentItems.length ? `${enrichmentItems.length} enrichment items failed` : '',
    !enrichmentItems.length && failedPageKeys.length ? `${failedPageKeys.length} enrichment pages failed` : '',
    promotionItems.length ? `${promotionItems.length} items could not be promoted` : '',
    skippedPages.length ? `${skippedPages.length} enrichment pages skipped` : '',
    skippedAdmissionPages.length ? `${skippedAdmissionPages.length} admission pages skipped` : '',
    stage1Light ? 'stage 1: orchestrator used light mode' : '',
    stage1Skipped ? 'stage 1: orchestrator skipped' : '',
    stage1Exhausted ? 'stage 1: orchestrator could not finish (homograph / NAOB division checks listed per word)' : '',
    stage2Exhausted ? 'stage 2: family injection skipped or not completed (roots listed per word)' : '',
    familySkipped ? (offsets[STAGE2_KEY] === 1 ? 'stage 2: family injection skipped' : 'family injection skipped') : '',
    orchestratorLight ? 'orchestrator ran without family and homograph steps' : '',
    orchestratorSkipped ? 'orchestrator stage skipped' : '',
    auditSkipped.length ? `audit steps skipped: ${auditSkipped.join(', ')}` : '',
    formsMissing.length ? `${formsMissing.length} lexemes without official forms` : '',
  ].filter(Boolean).join('; ');
  return { hasFailures, summary, message: counts || 'job failure lists could not be read' };
}

// D10 25.10.2026 (agreed, point 4): words stopped at the admission gate are
// split into "for review" (a reason from _shared/d10-review-decisions.ts) and
// real blockers. Function words (rejected by design) are neither. A gate item
// this read cannot see, or a read error, counts as a blocker (fail closed).
type ReviewEntry = { kind: 'gate' | 'translation' | 'orchestrator'; item_id?: string; lexeme_id?: string;
  word: string | null; pos: string | null; code: string };

async function gateReviewSplit(jobId: string, admissionBlocked: number):
  Promise<{ blocking: number; review: ReviewEntry[]; readError?: string }> {
  // D10 28.10.2026 (agreed): rows WITH an expression_id are read too. An
  // expression from the Lexeme360 network gets a catalog entry
  // (expression_id) but no card; with NO_CONFIRMED_WHOLE_UNIT_REGISTRATION it
  // is a review word, not a blocker (dra omsorg for, sette på gata). Before
  // it was not read here and was counted as an unexplained blocker.
  // C-1206-06: all such items by key (was `.limit(2000)`, which PostgREST cuts to 1000 without an error)
  let data: any[];
  try {
    data = await readAllByKey((after, size) => {
      let q = supabase.from('lexeme_processing_items')
        .select('id, status, current_stage, normalized_lemma, pos, lexeme_id, expression_id, result_summary')
        .eq('job_id', jobId).eq('current_stage', 'admission_gate')
        .is('lexeme_id', null).order('id').limit(size);
      if (after) q = q.gt('id', after);
      return q;
    }, (r: any) => r.id);
  } catch (error) {
    return { blocking: admissionBlocked, review: [], readError: safeStringify(error instanceof Error ? error.message : error) };
  }
  const review: ReviewEntry[] = [];
  let blocking = 0;
  let functionWords = 0;
  for (const row of (data ?? []) as any[]) {
    const summary = row?.result_summary ?? {};
    if (summary.promotion_status !== 'not_promoted') continue;
    const item = { status: row.status, current_stage: row.current_stage,
      admission_reason: summary.admission_reason, admission_status: summary.admission_status,
      promotion_status: summary.promotion_status };
    if (isFunctionWordItem(item)) { functionWords += 1; continue; }
    // D10 27.10.2026: a closed surface probe is rejected by design, like a function word
    if (isSurfaceProbeItem(item)) { functionWords += 1; continue; }
    if (isGateReviewItem(item)) {
      review.push({ kind: 'gate', item_id: String(row.id), word: row.normalized_lemma ?? null,
        pos: row.pos ?? null, code: String(summary.admission_reason) });
    } else {
      blocking += 1;
    }
  }
  const seen = review.length + blocking + functionWords;
  if (admissionBlocked > seen) blocking += admissionBlocked - seen;
  return { blocking, review };
}

// Lexemes of the job that carry the "for review" mark (translation).
async function markedReviewEntries(jobId: string): Promise<ReviewEntry[]> {
  // C-1206-06: all cards of the job (was `.limit(2000)` = 1000), the marks in chunks; a read error is listed in the
  // report (REVIEW_MARKS_READ_FAILED) instead of an empty list that looked like "no marks"
  const failed = [{ kind: 'orchestrator' as const, word: null, pos: null, code: 'REVIEW_MARKS_READ_FAILED' }];
  let rows: any[];
  try {
    rows = await readAllByKey((after, size) => {
      let q = supabase.from('lexeme_processing_items').select('id, lexeme_id')
        .eq('job_id', jobId).not('lexeme_id', 'is', null).order('id').limit(size);
      if (after) q = q.gt('id', after);
      return q;
    }, (r: any) => r.id);
  } catch { return failed; }
  const ids = [...new Set(rows.map((r) => String(r.lexeme_id)))];
  if (!ids.length) return [];
  const marked: string[] = [];
  for (let i = 0; i < ids.length; i += 500) {
    const { data, error: markedError } = await supabase.rpc('d10_ai_review_marked_v1', { p_lexeme_ids: ids.slice(i, i + 500) });
    if (markedError || !Array.isArray(data)) return failed;
    marked.push(...data.map(String));
  }
  if (!marked.length) return [];
  let lexemes: any[];
  try {
    lexemes = await readAllIn(marked, (chunk, after, size) => {
      let q = supabase.from('lexemes').select('id, lemma, pos').in('id', chunk).order('id').limit(size);
      if (after) q = q.gt('id', after);
      return q;
    }, (r: any) => r.id);
  } catch { return failed; }
  return lexemes.map((l) => ({ kind: 'translation' as const, lexeme_id: String(l.id),
    word: l.lemma ?? null, pos: l.pos ?? null, code: 'TRANSLATION_REVIEW' }));
}

async function countJobItems(jobId: string): Promise<number | null> {
  const { count, error } = await supabase
    .from('lexeme_processing_items')
    .select('id', { count: 'exact', head: true })
    .eq('job_id', jobId);
  return error ? null : count ?? 0;
}

function missingOfficialForms(offsets: Record<string, number>): string[] {
  return Object.keys(offsets)
    .filter((key) => key.startsWith(MISSING_OFFICIAL_FORMS_PREFIX))
    .map((key) => key.slice(MISSING_OFFICIAL_FORMS_PREFIX.length));
}

// D10 12.11.2026 (D10_job_continuity_v2, point 5): the problem-card cache of the
// job's cards is refreshed at once (only these cards, never the whole list).
// A failure is only logged; the 5-minute cron step catches up.
// C-1206-06: v2 in bounded portions with a continuation (the cards in id order); was v1 with LIMIT 1000 cards - the
// cards above it were neither swept for duplicates nor refreshed. Every portion is safe to repeat; a failed portion is
// retried once, then the rest is left to the cron step / night refresh (logged). v1 stays as the fallback when v2 is
// not there yet (migration not applied).
async function refreshJobProblemCards(jobId: string): Promise<void> {
  let after: string | null = null;
  for (let portion = 0; portion < 200; portion++) {
    let res: any = null;
    let err: unknown = null;
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        const { data, error } = await supabase.rpc('d10_problem_cards_refresh_job_v2', { p_job_id: jobId, p_after: after, p_limit: 300 });
        if (error) { err = error; if (portion === 0 && /d10_problem_cards_refresh_job_v2/.test(String(error.message ?? ''))) break; continue; }
        res = data; err = null; break;
      } catch (e) { err = e; }
    }
    if (err && portion === 0 && /d10_problem_cards_refresh_job_v2/.test(String((err as any)?.message ?? ''))) {
      try {
        const { error } = await supabase.rpc('d10_problem_cards_refresh_job_v1', { p_job_id: jobId });
        if (error) console.warn('[problem-cards] job refresh (v1) failed', jobId, safeStringify(error));
      } catch (e) { console.warn('[problem-cards] job refresh (v1) threw', jobId, e instanceof Error ? e.message : String(e)); }
      return;
    }
    if (err || !res?.ok) {
      console.warn('[problem-cards] job refresh portion failed; the cron step catches up', jobId, after, safeStringify(err ?? res));
      return;
    }
    if (res.sweep && res.sweep !== 'ok') console.warn('[problem-cards] identity sweep portion', jobId, after, res.sweep);
    if (res.done === true || !res.next_after) return;
    after = String(res.next_after);
  }
  console.warn('[problem-cards] job refresh stopped after 200 portions', jobId);
}

// D10 12.11.2026 (D10_job_continuity_v2): a job that ran to the end is
// 'completed'; what could not be finished is listed (report + review items)
// and shown in the job window, the job history and "Problem words".
async function finishJobWithProblems(
  jobId: string,
  state: SupervisorState,
  extra: Record<string, unknown> = {},
): Promise<Record<string, unknown>> {
  const report = await jobFailureReport(jobId, state.enrichment_offsets);
  const gate = await gateReviewSplit(jobId, 0);
  const reviewItems = [...gate.review, ...(await markedReviewEntries(jobId)),
    ...(await orchestratorReviewEntries(jobId, state.enrichment_offsets))];
  const updated = await updateJobStatus(jobId, 'completed', {
    ...report.summary,
    ...extra,
    execution_completed: true,
    completed_with_problems: report.hasFailures || gate.blocking > 0 || reviewItems.length > 0,
    problem_message: report.hasFailures ? report.message : null,
    supervisor_completed_at: new Date().toISOString(),
    supervisor_last_error: null,
    supervisor_failed_step: null,
    review_items: reviewItems,
    review_count: reviewItems.length,
  });
  if (!updated) {
    state.last_error = 'could not write the completed status';
    await saveState(state);
    return { job_id: jobId, stage: state.stage, step: 'job-finish', classification: 'retryable_error' };
  }
  state.stage = 'done';
  state.last_error = null;
  await saveState(state);
  await refreshJobProblemCards(jobId);
  return { job_id: jobId, stage: state.stage, step: 'job-finish', classification: 'success',
    completed_with_problems: true, problem_message: report.message, ...extra };
}

// C-1204-02 (agreed 04.12.2026, replaces the light mode and the skipped stage of D10_job_continuity_v2):
// the orchestrator cannot finish this stage. Mark the stage exhausted, go on with what is promoted;
// the final report lists every item that missed the step (orchestratorReviewEntries).
async function exhaustOrchestrator(
  jobId: string,
  state: SupervisorState,
  reason: string,
): Promise<Record<string, unknown>> {
  const stage2 = state.enrichment_offsets[STAGE2_KEY] === 1;
  state.enrichment_offsets[stage2 ? ORCHESTRATOR_EXHAUSTED_STAGE2_KEY : ORCHESTRATOR_EXHAUSTED_STAGE1_KEY] = 1;
  delete state.enrichment_offsets[ORCHESTRATOR_RETRY_KEY];
  clearInfraWait(state.enrichment_offsets);
  state.stage = 'enrichment';
  state.last_error = `orchestrator could not finish stage ${stage2 ? 2 : 1}, job continues with promoted items: ${reason.slice(0, 1500)}`;
  await saveState(state);
  return { job_id: jobId, stage: state.stage, step: 'job-orchestrator/exhausted',
    classification: 'success', orchestrator_exhausted_stage: stage2 ? 2 : 1, detail: state.last_error };
}

// C-1204-02: an infrastructure failure of a step: wait with a growing pause, attempts are not counted.
// Returns null when the wait limit is reached; the caller then gives up on the step (per-item report).
async function infraWait(
  jobId: string,
  state: SupervisorState,
  step: string,
  reason: string,
): Promise<Record<string, unknown> | null> {
  const plan = planInfraWait(state.enrichment_offsets, Date.now(), INFRA_WAIT_LIMIT_MS);
  if (plan.kind === 'limit_reached') {
    console.warn('[infra-wait] limit reached', jobId, step, plan.waitedMs);
    return null;
  }
  state.enrichment_offsets[INFRA_WAIT_SINCE_KEY] = plan.sinceMs;
  state.enrichment_offsets[INFRA_WAIT_STEP_KEY] = plan.step;
  state.enrichment_offsets[INFRA_WAIT_UNTIL_KEY] = plan.untilMs;
  state.last_error = `infrastructure wait ${plan.step} (${step}), next try ${new Date(plan.untilMs).toISOString()}: ${reason.slice(0, 1200)}`;
  await saveState(state);
  return { job_id: jobId, stage: state.stage, step, classification: 'retryable_error', infra_wait: true,
    retry_after_cooldown: true, retry_at: new Date(plan.untilMs).toISOString(), detail: state.last_error };
}

// C-1204-02: what an exhausted orchestrator stage left undone, per word (review_items of the job).
async function orchestratorReviewEntries(jobId: string, offsets: Record<string, number>): Promise<ReviewEntry[]> {
  const entries: ReviewEntry[] = [];
  if (offsets[ORCHESTRATOR_EXHAUSTED_STAGE1_KEY] === 1) {
    const { data, error } = await supabase.rpc('d10_homograph_candidates_for_job_v1', { p_job_id: jobId, p_limit: 200 });
    if (error) {
      entries.push({ kind: 'orchestrator', word: null, pos: null, code: 'HOMOGRAPH_CHECK_LIST_READ_FAILED' });
    } else {
      const seen = new Set<string>();
      for (const row of (Array.isArray(data) ? data : []) as any[]) {
        const id = String(row?.main_lexeme_id ?? '');
        if (!id || seen.has(id)) continue;
        seen.add(id);
        entries.push({ kind: 'orchestrator', lexeme_id: id, word: row?.lemma ?? null, pos: row?.pos ?? null,
          code: 'HOMOGRAPH_CHECK_NOT_DONE' });
      }
      // NAOB division (cards II/III of nouns without an Ordbøkene article) has no per-word list yet
      entries.push({ kind: 'orchestrator', word: null, pos: null, code: 'NAOB_DIVISION_NOT_CHECKED' });
    }
  }
  if (offsets[ORCHESTRATOR_EXHAUSTED_STAGE2_KEY] === 1 || (offsets[STAGE2_KEY] === 1 && offsets[FAMILY_INJECTION_SKIPPED_KEY] === 1)) {
    const stage2Started = Number(offsets[STAGE2_STARTED_KEY] ?? 0);
    // C-1206-06: all cards of the job by key (was `.limit(2000)` = 1000)
    let data: any[] | null = null;
    let error: unknown = null;
    try {
      data = await readAllByKey((after, size) => {
        let q = supabase.from('lexeme_processing_items')
          .select('id, lexeme_id, normalized_lemma, pos, created_at, result_summary')
          .eq('job_id', jobId).not('lexeme_id', 'is', null).order('id').limit(size);
        if (after) q = q.gt('id', after);
        return q;
      }, (r: any) => r.id);
    } catch (e) { error = e; }
    if (error) {
      entries.push({ kind: 'orchestrator', word: null, pos: null, code: 'FAMILY_ROOT_LIST_READ_FAILED' });
    } else {
      const seen = new Set<string>();
      for (const row of (data ?? []) as any[]) {
        const created = Date.parse(String(row?.created_at ?? ''));
        // stage-1 words are the family roots: items created before stage 2 started, not expressions
        if (stage2Started > 0 && Number.isFinite(created) && created >= stage2Started) continue;
        if (row?.pos === 'expression') continue;
        if (row?.result_summary?.match_strategy === 'lexeme360_family_injection') continue;
        const id = String(row.lexeme_id);
        if (seen.has(id)) continue;
        seen.add(id);
        entries.push({ kind: 'orchestrator', lexeme_id: id, word: row?.normalized_lemma ?? null, pos: row?.pos ?? null,
          code: 'FAMILY_NOT_ADDED_OR_INCOMPLETE' });
      }
    }
  }
  return entries;
}


function networkRetryKey(chain: Chain, offset: number): string {
  return `${NETWORK_RETRY_PREFIX}${chain}__${offset}`;
}

function auditRetryKey(step: 'admission' | 'completion', offset: number): string {
  return `${AUDIT_RETRY_PREFIX}${step}__${offset}`;
}

function failedPages(offsets: Record<string, number>): string[] {
  return Object.keys(offsets).filter((key) => key.startsWith(FAILED_PAGE_PREFIX));
}


type WorkerCallResult = {
  ok: boolean;
  status: number;
  data: any;
  network_error?: string;
};

type Classification =
  | 'success'
  | 'retryable_error'
  | 'permanent_error'
  | 'blocked_manual_review';

type SupervisorState = {
  job_id: string;
  stage: 'orchestrator' | 'enrichment' | 'audit' | 'done' | 'needs_manual_review';
  enrichment_chain_index: number;
  enrichment_offsets: Record<string, number>;
  audit_offset: number;
  last_error: string | null;
};

type AppliedCompletionEnforcementSummary = Omit<
  CompletionEnforcementSummary,
  'enforcement_applied'
> & {
  enforcement_applied: true;
  rollout_mode: CompletionEnforcementRollout['mode'];
  enforced_status: 'completed' | 'needs_manual_review';
  enforced_at: string;
};

function isCompletionEnforcementSummary(
  value: unknown,
): value is CompletionEnforcementSummary {
  if (!value || typeof value !== 'object') return false;
  const summary = value as Record<string, unknown>;
  return summary.shadow_mode === false &&
    summary.enforcement_applied === false &&
    (summary.decision === 'allow_completed' ||
      summary.decision === 'needs_manual_review') &&
    typeof summary.learner_ready === 'boolean' &&
    typeof summary.snapshot_token === 'string' &&
    typeof summary.contract_version === 'string';
}

function applyCompletionEnforcementSummary(
  summary: CompletionEnforcementSummary,
  rollout: CompletionEnforcementRollout,
  status: AppliedCompletionEnforcementSummary['enforced_status'],
): AppliedCompletionEnforcementSummary {
  return {
    ...summary,
    enforcement_applied: true,
    rollout_mode: rollout.mode,
    enforced_status: status,
    enforced_at: new Date().toISOString(),
  };
}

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
  } catch {
    return String(value);
  }
}

// C-1123-16 (diagnostics only): the worker calls of the current step of each job (jobs of a tick run in parallel,
// so per job id). processJobForTick resets it before a step and writes it into the step log as worker_calls.
// C-1207-18: kept in the context of the run (runScope), not in a map shared by the runs of this process
function recordWorkerCall(name: string, payload: Record<string, unknown>, startedAt: number, status: number,
  timedOut: boolean): void {
  const jobId = typeof payload.job_id === 'string' ? payload.job_id : null;
  const calls = jobId ? currentRun(jobId)?.workerCalls ?? undefined : undefined;
  if (!calls || calls.length >= 12) return;
  const endedAt = Date.now();
  const deadline = Date.parse(String(payload.deadline_at ?? ''));
  calls.push({ worker: name, started_at: startedAt, ms: endedAt - startedAt,
    deadline_ms: Number.isFinite(deadline) ? deadline - startedAt : null,
    over_deadline_ms: Number.isFinite(deadline) ? endedAt - deadline : null, status, timeout: timedOut });
}

async function callWorker(
  name: string,
  payload: Record<string, unknown>,
  timeoutMs = WORKER_TIMEOUT_MS,
): Promise<WorkerCallResult> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  const callStartedAt = Date.now();

  try {
    const response = await fetch(`${SUPABASE_URL}/functions/v1/${name}`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(payload),
      signal: controller.signal,
    });

    const text = await response.text().catch(() => '');

    let data: any;
    try {
      data = JSON.parse(text);
    } catch {
      data = { raw: text };
    }

    recordWorkerCall(name, payload, callStartedAt, response.status, false);
    return {
      ok: response.ok && data?.ok !== false,
      status: response.status,
      data,
    };
  } catch (fetchError) {
    recordWorkerCall(name, payload, callStartedAt, 0, true);
    return {
      ok: false,
      status: 0,
      data: {
        error: safeStringify(fetchError),
        timeout: true,
        worker: name,
      },
      network_error: `fetch to ${name} failed: ${safeStringify(fetchError)}`,
    };
  } finally {
    clearTimeout(timer);
  }
}

function classifyWorkerResult(result: WorkerCallResult): Classification {
  if (result.network_error) return 'retryable_error';

  if (typeof result.data?.failed === 'number' && result.data.failed > 0) {
    if ((result.data?.permanent ?? 0) > 0) return 'blocked_manual_review';
    if ((result.data?.retryable ?? 0) > 0) return 'retryable_error';
    return 'retryable_error';
  }

  const text = JSON.stringify(result.data ?? '').toLowerCase();

  if (!result.ok) {
    if (
      result.status === 0 ||
      result.status === 429 ||
      result.status === 500 ||
      result.status === 502 ||
      result.status === 503 ||
      result.status === 504 ||
      /"status"\s*:\s*5\d\d/.test(text) ||
      text.includes('timeout') ||
      text.includes('temporarily') ||
      text.includes('unavailable') ||
      text.includes('high demand') ||
      text.includes('wallclocktime') ||
      text.includes('worker_resource_limit') ||
      text.includes('earlydrop') ||
      text.includes('resource_exhausted') ||
      text.includes('quota')
    ) {
      return 'retryable_error';
    }

    return 'permanent_error';
  }

  if ((result.data?.failed ?? 0) > 0) {
    if ((result.data?.retryable ?? 0) > 0 && (result.data?.permanent ?? 0) === 0) {
      return 'retryable_error';
    }

    if ((result.data?.permanent ?? 0) > 0) {
      return 'blocked_manual_review';
    }

    return 'retryable_error';
  }

  if ((result.data?.error_count ?? 0) > 0) {
    if (
      text.includes('503') ||
      text.includes('429') ||
      text.includes('unavailable') ||
      text.includes('high demand')
    ) {
      return 'retryable_error';
    }

    return 'blocked_manual_review';
  }

  if ((result.data?.audit_errors ?? 0) > 0) {
    if (
      text.includes('502') ||
      text.includes('503') ||
      text.includes('429') ||
      text.includes('bad gateway') ||
      text.includes('unavailable') ||
      text.includes('high demand') ||
      text.includes('timeout')
    ) {
      return 'retryable_error';
    }

    return 'blocked_manual_review';
  }

  return 'success';
}

async function loadState(jobId: string): Promise<SupervisorState> {
  const { data, error } = await supabase
    .from('pipeline_supervisor_state')
    .select('*')
    .eq('job_id', jobId)
    .maybeSingle();

  if (error) {
    console.error('pipeline-supervisor: failed to load state', jobId, safeStringify(error));
  }

  if (data) {
    return withCurrentChainOrder({
      job_id: jobId,
      stage: data.stage,
      enrichment_chain_index: data.enrichment_chain_index ?? 0,
      enrichment_offsets: data.enrichment_offsets ?? {},
      audit_offset: data.audit_offset ?? 0,
      last_error: data.last_error ?? null,
    });
  }

  return {
    job_id: jobId,
    stage: 'orchestrator',
    enrichment_chain_index: 0,
    enrichment_offsets: { [CHAIN_ORDER_KEY]: CHAIN_ORDER },
    audit_offset: 0,
    last_error: null,
  };
}

// C-1201-15: the last real error stays in last_error_kept (+ its time) after last_error is cleared by a later
// successful step or the finish; a state without an error leaves the kept one as it is. Without the column (SQL of
// C-1201-15 not applied yet) the state is saved as before.
let keptErrorColumns = true;
function keptError(lastError: string | null): Record<string, unknown> {
  if (!keptErrorColumns || !lastError || lastError === '__second_pass_incomplete__') return {};
  return { last_error_kept: lastError.slice(0, 2000), last_error_kept_at: new Date().toISOString() };
}

async function saveState(state: SupervisorState): Promise<boolean> {
  const row = () => ({
    job_id: state.job_id,
    stage: state.stage,
    enrichment_chain_index: state.enrichment_chain_index,
    enrichment_offsets: state.enrichment_offsets,
    audit_offset: state.audit_offset,
    last_error: state.last_error,
    updated_at: new Date().toISOString(),
    ...keptError(state.last_error),
  });
  // C-1207-18: only the lock owner writes the state, with the token of ITS run (runScope: the context of this run,
  // never re-read from anything shared by the runs of this process); a late handler of an old run keeps its old token
  // and changes nothing. Outside a run nothing is written (every step runs inside a claimed run).
  const run = currentRun(state.job_id);
  if (!run) { console.error('pipeline-supervisor: state not saved, no claimed run of this job', state.job_id); return false; }
  const { updated_at: _u, job_id: _j, ...columns } = row() as Record<string, unknown>;
  if (!keptErrorColumns) { delete columns.last_error_kept; delete columns.last_error_kept_at; }
  const { data: saved, error: saveError } = await supabase.rpc('d10_supervisor_save_state_v2',
    { p_job_id: state.job_id, p_token: run.token, p_row: columns });
  if (saveError) { console.error('pipeline-supervisor: failed to save state', state.job_id, safeStringify(saveError)); return false; }
  if (saved !== true) {
    run.lockLost = true;
    console.error('pipeline-supervisor: state not saved, the lock belongs to another run', state.job_id);
    return false;
  }
  return true;
}

// D10 02.11.2026 (agreed, D10_lexeme360_queue_v1): family 360 counts are
// recomputed from a queue (private.lexeme360_refresh_queue_v1), not inside the
// writers' transactions. Before a job gets its terminal status the queue is
// drained, so the 360 icons of the job's cards are stored when the status
// changes. Bounded (6 rounds); a card held by a running writer is finished by
// the pg_cron drain (every 10 s). Never breaks the job: errors are only logged.
async function drainLexeme360Queue(jobId: string): Promise<void> {
  for (let round = 0; round < 6; round++) {
    try {
      const { data, error } = await supabase.rpc('lexeme360_refresh_drain_v1', { p_max_lexemes: 500 });
      if (error) {
        console.warn('[lexeme360-queue] drain failed', jobId, safeStringify(error));
        return;
      }
      const pending = Number(data?.pending ?? 0);
      if (pending === 0) return;
      if (data?.busy === true) {
        await new Promise((resolve) => setTimeout(resolve, 1000));
      } else if (Number(data?.processed ?? 0) === 0) {
        return;
      }
    } catch (drainThrow) {
      console.warn('[lexeme360-queue] drain threw', jobId, drainThrow instanceof Error ? drainThrow.message : String(drainThrow));
      return;
    }
  }
  console.warn('[lexeme360-queue] cards still queued after drain rounds (pg_cron finishes them)', jobId);
}

async function updateJobStatus(
  jobId: string,
  status: string,
  summaryPatch?: Record<string, unknown>,
  completionPhase: 'final' | 'provisional' = 'final',
): Promise<boolean> {
  if (status === 'completed' || status === 'needs_manual_review') {
    await drainLexeme360Queue(jobId);
  }

  const payload: Record<string, unknown> = {
    status,
    updated_at: new Date().toISOString(),
  };

  if (summaryPatch) {
    const { data: existing } = await supabase
      .from('lexeme_processing_jobs')
      .select('summary')
      .eq('id', jobId)
      .maybeSingle();

    payload.summary = {
      ...(existing?.summary ?? {}),
      ...summaryPatch,
    };
  }

  const finalTerminal = completionPhase === 'final' &&
    (status === 'completed' || status === 'needs_manual_review');
  if (finalTerminal) payload.finished_at = payload.updated_at;

  const { error } = await supabase
    .from('lexeme_processing_jobs')
    .update(payload)
    .eq('id', jobId);

  if (error) {
    console.error('pipeline-supervisor: failed to update job status', jobId, status, safeStringify(error));
    return false;
  }

  // D10 26.10.2026 (agreed, variant 1): a card of the job without an accepted
  // verification but with an Ordbøkene article of its part of speech bound
  // (old record on the grey path) gets its verification written, before the
  // completion check looks at the cards. Never breaks the job.
  if (status === 'completed' || status === 'needs_manual_review') {
    try {
      const { data, error: verifyError } = await supabase.rpc('d10_verify_bound_gray_cards_v1', { p_job_id: jobId });
      if (verifyError) console.warn('[bound-gray-verify] failed', jobId, safeStringify(verifyError));
      else if (data === -1) console.warn('[bound-gray-verify] returned -1', jobId);
    } catch (verifyThrow) {
      console.warn('[bound-gray-verify] threw', jobId, verifyThrow instanceof Error ? verifyThrow.message : String(verifyThrow));
    }
  }

  // D10 25.10.2026 (agreed): content versioning "after" (translations, forms,
  // examples) when the job ends; only changed parts, change_type
  // 'content_version'. Defer this comparison until the final status has been saved.
  // Never breaks the job: an error is only logged.
  if (completionPhase === 'final' && (status === 'completed' || status === 'needs_manual_review')) {
    try {
      const { data, error: versionError } = await supabase.rpc('d10_log_job_content_changes_v1', { p_job_id: jobId });
      if (versionError) console.warn('[content-versioning] log failed', jobId, safeStringify(versionError));
      else if (data === -1) console.warn('[content-versioning] log returned -1', jobId);
    } catch (versionThrow) {
      console.warn('[content-versioning] log threw', jobId, versionThrow instanceof Error ? versionThrow.message : String(versionThrow));
    }
  }

  // D10 27.10.2026 (agreed, D10_synonym_child_job_v1): NAOB synonym
  // candidates of the finished job are collected; a finished child job
  // ('synonym_candidate') records its target cards; the next child job is
  // created only when synonym_pipeline_config.pipeline_enabled. Idempotent
  // (it may run for the provisional and the final status). Never breaks the
  // job: an error is only logged.
  if (status === 'completed' || status === 'needs_manual_review') {
    try {
      const { data, error: synonymError } = await supabase.rpc('d10_synonym_after_job_v1', { p_job_id: jobId });
      if (synonymError) console.warn('[synonym-child-job] failed', jobId, safeStringify(synonymError));
      else if (data?.ok === false) console.warn('[synonym-child-job] returned error', jobId, safeStringify(data));
    } catch (synonymThrow) {
      console.warn('[synonym-child-job] threw', jobId, synonymThrow instanceof Error ? synonymThrow.message : String(synonymThrow));
    }
    // C-1123-09 (agreed 23.11.2026, query 659: job-finish up to 119 s, the cron call waits 120 s): the background workers
    // are only WOKEN here - they answer at once and work in the background, pg_cron picks up what a wake misses. The
    // four wakes ran one after another with 15 s each; now they run in parallel with a short wait (8 s). Same checks,
    // same workers, same order of the data: only the waiting is shorter.
    const WAKE_TIMEOUT_MS = 8_000;
    const wake = async (label: string, pending: () => Promise<boolean>, worker: string) => {
      try {
        if (!(await pending())) return;
        const woke = await callWorker(worker, { reason: 'after_job', job_id: jobId }, WAKE_TIMEOUT_MS);
        if (!woke.ok) console.warn(`[${label}] wake failed`, jobId, safeStringify(woke.data));
      } catch (wakeThrow) {
        console.warn(`[${label}] wake threw`, jobId, wakeThrow instanceof Error ? wakeThrow.message : String(wakeThrow));
      }
    };
    const pendingCount = async (label: string, rpc: string): Promise<boolean> => {
      const { data, error } = await supabase.rpc(rpc);
      if (error) { console.warn(`[${label}] pending check failed`, jobId, safeStringify(error)); return false; }
      return Number(data ?? 0) > 0;
    };
    await Promise.allSettled([
      // D10 28.10.2026 (agreed, stage B): the synonym verifier, when pairs wait (no cron)
      wake('synonym-verifier', () => pendingCount('synonym-verifier', 'd10_synonym_verifier_pending_v1'), 'synonym-verifier'),
      // D10 08.11.2026 (agreed, D10_expression_category_v1): expression categories left by the rules
      wake('expression-category', () => pendingCount('expression-category', 'd10_expr_category_pending_v1'), 'expression-category-worker'),
      // C-1117-21 (agreed 17.11.2026): the AI check of the main Lexin sense of the job's words
      wake('main-sense-ai', () => pendingCount('main-sense-ai', 'd10_main_sense_ai_pending_v1'), 'main-sense-ai-worker'),
      // C-1119-05 (agreed 19.11.2026): frequency and display level - put the job's units in the queue first
      wake('frequency-level', async () => {
        if (!finalTerminal) return false;
        const { data: queued, error: frequencyQueueError } = await supabase.rpc('d10_frequency_enqueue_job_v1', { p_job_id: jobId });
        if (frequencyQueueError) console.warn('[frequency-level] enqueue failed', jobId, safeStringify(frequencyQueueError));
        return Number(queued ?? 0) > 0 || await pendingCount('frequency-level', 'd10_frequency_pending_v1');
      }, 'frequency-level-worker'),
    ]);
  }

  return true;
}

async function checkEnrichmentPending(jobId: string): Promise<boolean> {
  const { data, error } = await supabase
    .from('lexeme_processing_jobs')
    .select('summary')
    .eq('id', jobId)
    .maybeSingle();

  if (error) {
    console.error(
      'pipeline-supervisor: checkEnrichmentPending failed to load job summary',
      jobId,
      safeStringify(error),
    );
    return false;
  }

  return Boolean(data?.summary?.enrichment_pending);
}

async function countItemsAtStage(jobId: string, stage: string): Promise<number> {
  const { count, error } = await supabase
    .from('lexeme_processing_items')
    .select('id', { count: 'exact', head: true })
    .eq('job_id', jobId)
    .eq('current_stage', stage);
  if (error) throw new Error(`Cannot count ${stage} items: ${safeStringify(error)}`);
  return count ?? 0;
}

// C-1207-18: one claimed run of one job (a tick or a manual step). The token comes from the claim and lives only in this
// object; the run's code reaches it through runScope (AsyncLocalStorage), so a newer run of the same job in the same
// process never changes the token an older (late) run uses.
export type SupervisorRun = { jobId: string; token: string; longStep: boolean; lockLost: boolean;
  infraWait: boolean; workerCalls: Array<Record<string, unknown>> | null };
const runScope = new AsyncLocalStorage<SupervisorRun>();
export function currentRun(jobId: string): SupervisorRun | undefined {
  const run = runScope.getStore();
  return run && run.jobId === jobId ? run : undefined;
}
export function withRun<T>(run: SupervisorRun, fn: () => Promise<T>): Promise<T> { return runScope.run(run, fn); }

// the token of a new run, or null (another live run holds the job)
async function claimJob(jobId: string): Promise<string | null> {
  const { data, error } = await supabase.rpc('d10_supervisor_claim_v2', {
    p_job_id: jobId,
    p_stale_seconds: LOCK_STALE_SECONDS,
  });

  if (error) {
    console.error('pipeline-supervisor: claim failed', jobId, safeStringify(error));
    return null;
  }
  return typeof data === 'string' && data ? data : null;
}
export function newRun(jobId: string, token: string): SupervisorRun {
  return { jobId, token, longStep: false, lockLost: false, infraWait: false, workerCalls: null };
}

// false: the lock is not ours any more (a newer run claimed it) - the caller stops and writes nothing
async function renewJobLock(run: SupervisorRun): Promise<boolean> {
  const { data, error } = await supabase.rpc('d10_supervisor_renew_v2', { p_job_id: run.jobId, p_token: run.token });
  if (error) {
    console.error('pipeline-supervisor: lock renewal failed', run.jobId, safeStringify(error));
    return false;
  }
  if (data !== true) run.lockLost = true;
  return data === true;
}

async function releaseJob(run: SupervisorRun): Promise<void> {
  run.longStep = false;
  const { error } = await supabase.rpc('d10_supervisor_release_v2', {
    p_job_id: run.jobId,
    p_token: run.token,
  });

  if (error) {
    console.error('pipeline-supervisor: release failed', run.jobId, safeStringify(error));
  }
}

async function finalizeWithCompletionEnforcement(
  jobId: string,
  state: SupervisorState,
  rollout: CompletionEnforcementRollout,
  legacyAuditResult: WorkerCallResult,
): Promise<Record<string, unknown>> {
  // Snapshot RPC accepts only terminal jobs. During enforcement the DB job is
  // provisionally terminal, while supervisor state deliberately stays on
  // `audit`. Package 3A read-side still refuses to expose `completed` unless
  // the same completion contract evaluates learner_ready=true.
  const terminalPrepared = await updateJobStatus(jobId, 'completed', undefined, 'provisional');

  if (!terminalPrepared) {
    state.last_error = 'completion contract gate could not prepare terminal snapshot';
    await saveState(state);
    return {
      job_id: jobId,
      stage: state.stage,
      step: 'completion-contract-enforcement',
      classification: 'retryable_error',
      enforcement_applied: false,
      reason: state.last_error,
    };
  }

  const contractResult = await callWorker('job-completion-auditor', {
    job_id: jobId,
    mode: 'contract_enforce',
  });
  const rawSummary = contractResult.data?.summary;

  if (!contractResult.ok || !isCompletionEnforcementSummary(rawSummary)) {
    const error = safeStringify(
      contractResult.network_error ?? contractResult.data ??
        'INVALID_COMPLETION_ENFORCEMENT_RESPONSE',
    );
    const failureSummary = buildCompletionEnforcementFailureSummary(
      error,
      rollout.mode,
    );
    // D10_job_continuity_v2: the job ran to the end; a contract evaluation
    // error is recorded, the job is completed (problems are listed).
    const statusUpdated = await updateJobStatus(jobId, 'completed', {
      [COMPLETION_ENFORCEMENT_SUMMARY_FIELD]: failureSummary,
      execution_completed: true,
      completion_contract_error: error,
    });

    if (statusUpdated) {
      state.stage = 'done';
      state.last_error = error;
      await saveState(state);
    } else {
      state.last_error = `completion contract failed closed, but status update failed: ${error}`;
      await saveState(state);
    }

    return {
      job_id: jobId,
      stage: state.stage,
      step: 'completion-contract-enforcement',
      classification: statusUpdated
        ? 'blocked_manual_review'
        : 'retryable_error',
      enforcement_applied: statusUpdated,
      reason: 'contract_evaluation_failed',
      detail: contractResult.data,
    };
  }

  const allowCompleted = rawSummary.decision === 'allow_completed' &&
    rawSummary.learner_ready === true;
  // D10_job_continuity_v2: the contract decision is reported, never a stop:
  // a job that reached this point ran to the end and is completed.
  const enforcedStatus = 'completed' as const;
  const appliedSummary = applyCompletionEnforcementSummary(
    rawSummary,
    rollout,
    enforcedStatus,
  );
  const statusUpdated = await updateJobStatus(jobId, enforcedStatus, {
    [COMPLETION_ENFORCEMENT_SUMMARY_FIELD]: appliedSummary,
    execution_completed: true,
    ...(allowCompleted
      ? {
        supervisor_completed_at: new Date().toISOString(),
        supervisor_last_error: null,
      }
      : {
        supervisor_last_error:
          `completion contract blocked completion: ${rawSummary.decision_reason}`,
      }),
  });

  if (!statusUpdated) {
    state.last_error =
      `completion contract decision could not update job status: ${enforcedStatus}`;
    await saveState(state);
    return {
      job_id: jobId,
      stage: state.stage,
      step: 'completion-contract-enforcement',
      classification: 'retryable_error',
      enforcement_applied: false,
      decision: rawSummary.decision,
      reason: state.last_error,
    };
  }

  state.stage = 'done';
  state.last_error = allowCompleted
    ? null
    : `completion contract listed problems: ${rawSummary.decision_reason}`;
  const stateSaved = await saveState(state);
  await refreshJobProblemCards(jobId);

  return {
    job_id: jobId,
    stage: state.stage,
    step: 'completion-contract-enforcement',
    classification: allowCompleted ? 'success' : 'blocked_manual_review',
    items_checked: legacyAuditResult.data?.items_checked,
    items_still_incomplete_after_heal:
      legacyAuditResult.data?.items_still_incomplete_after_heal,
    has_more: false,
    enforcement_applied: true,
    rollout_mode: rollout.mode,
    rollout_reason: rollout.reason,
    decision: rawSummary.decision,
    decision_reason: rawSummary.decision_reason,
    learner_ready: rawSummary.learner_ready,
    state_saved: stateSaved,
    contract_enforcement: appliedSummary,
  };
}

// C-1114-03: called where the completion audit would end the job. Stage 1 ends here: the job is NOT terminal,
// it gets "stage 1 completed" in its summary and starts stage 2 (orchestrator with the family step, then the
// chains again from the first one — items already done are skipped by the per-item ledger — and the completion
// audit again). Returns null when the job has to finish now: stage 2 already ran, a synonym child job (no family),
// or the family step is switched off for this job (failed 3 times / light mode).
// C-1114-03 / C-1114-07: the chains, the admission and the second audit pass start again (new items of stage 2);
// items already done are skipped by the per-item ledger
// C-1207-16: back to the AI chains only (their pages from the first, their coverage sweeps cleared); the chains after them
// run their end checks again (their offsets stay at the end); items with a final outcome are skipped by the journal
export function rerouteAiChains(state: SupervisorState): void {
  for (const chain of AI_CHAINS_FOR_REROUTE) {
    delete state.enrichment_offsets[chain];
    delete state.enrichment_offsets[`${COVERAGE_SWEEP_PREFIX}${chain}`];
  }
  delete state.enrichment_offsets['__d10_audit_heal_pass'];
  state.enrichment_chain_index = ENRICHMENT_CHAINS.indexOf('expression_ai_fallback');
  state.audit_offset = 0;
  state.stage = 'enrichment';
  state.last_error = null;
}

function resetChainsForStage2(state: SupervisorState): void {
  for (const chain of ENRICHMENT_CHAINS) delete state.enrichment_offsets[chain];
  delete state.enrichment_offsets[ADMISSION_COMPLETE_KEY];
  delete state.enrichment_offsets[ADMISSION_PAGE_KEY];
  delete state.enrichment_offsets[ADMISSION_ROOT_KEY];
  delete state.enrichment_offsets['__d10_audit_heal_pass'];
  // the new items of stage 2 go through the pre-enrichment admission too
  delete state.enrichment_offsets['__d10_pre_enrichment_admission_page_v1'];
  delete state.enrichment_offsets['__d10_pre_enrichment_admission_done_v1'];
  delete state.enrichment_offsets['__d10_pre_enrichment_admission_retry_v1'];
  state.enrichment_chain_index = 0;
  state.audit_offset = 0;
  state.stage = 'orchestrator';
  state.last_error = null;
}

// C-1122-11: retain the call point for old in-flight states, but never pull late answers.
async function stage2ResolverHold(jobId: string, state: SupervisorState): Promise<Record<string, unknown> | null> {
  if (state.enrichment_offsets[STAGE2_SCOPE_FROZEN_KEY] === 1) return null;
  try {
    await sealStage2Synonyms(supabase, jobId);
    state.enrichment_offsets[STAGE2_SCOPE_FROZEN_KEY] = 1;
    delete state.enrichment_offsets[STAGE2_RESOLVER_WAIT_KEY];
    delete state.enrichment_offsets[STAGE2_RESOLVER_PROGRESS_KEY];
    delete state.enrichment_offsets[STAGE2_RESOLVER_WAITING_KEY];
    state.last_error = null;
    await saveState(state);
    return null;
  } catch {
    return {job_id:jobId,stage:state.stage,step:'stage2-synonym-scope',classification:'retryable_error',
      reason:'STAGE2_SYNONYM_SCOPE_SEAL_FAILED'};
  }
}

async function startStage2IfDue(jobId: string, state: SupervisorState, reason: string): Promise<Record<string, unknown> | null> {
  // C-1122-11: stage 2 already ran -> seal legacy state, never append resolver answers
  if (state.enrichment_offsets[STAGE2_KEY] === 1) return await stage2ResolverHold(jobId, state);
  // C-1114-09 (decided 14.11: no synonym child jobs from a text analysis): stage 2 runs in the failure modes too
  // Stage 2 gets its own orchestrator budget; synonyms stay in the same job.
  const { data: jobRow, error: jobError } = await supabase.from('lexeme_processing_jobs')
    .select('input_type').eq('id', jobId).maybeSingle();
  if (jobError) {
    // C-1114-09: retried like any step (finishing here would send the synonyms to child jobs at completion)
    console.warn('pipeline-supervisor: stage 2 check failed, retried', jobId, safeStringify(jobError));
    return { job_id: jobId, stage: state.stage, step: 'stage2-start', classification: 'retryable_error',
      reason: safeStringify(jobError) };
  }
  if (jobRow?.input_type === 'synonym_candidate') return null;

  const resumed = await updateJobStatus(jobId, 'processing', {
    stage1_completed_at: new Date().toISOString(),
    stage1_end_reason: reason,
    job_stage: 2,
    // the orchestrator must not skip a "done" job before the family step (C-1113-14 flag)
    family_post_steps_pending: true,
  });
  if (!resumed) {
    return { job_id: jobId, stage: state.stage, step: 'stage2-start', classification: 'retryable_error',
      reason: 'could not mark stage 1 completed' };
  }
  // C-1114-05: the synonyms of the stage-1 items are collected now and their targets become items of THIS job
  // (full chain in stage 2). Idempotent. Failures use the bounded retry below; completion never creates child jobs.
  let stage2Synonyms: unknown = null;
  let synonymsFailure: string | null = null;
  try {
    const { data, error: synonymsError } = await supabase.rpc('d10_job_stage2_synonyms_v1', { p_job_id: jobId });
    if (synonymsError) {
      synonymsFailure = safeStringify(synonymsError);
      console.warn('[stage2-synonyms] failed', jobId, synonymsFailure);
    }
    else stage2Synonyms = data;
    if (!synonymsError) await sealStage2Synonyms(supabase, jobId);
  } catch (synonymsThrow) {
    synonymsFailure = synonymsThrow instanceof Error ? synonymsThrow.message : String(synonymsThrow);
    console.warn('[stage2-synonyms] threw', jobId, synonymsFailure);
  }
  // C-1114-09: a failure is retried like any step (no fallback to child jobs). After 3 attempts the job goes on
  // without them; the summary records it, so completion does not send them to child jobs either.
  if (synonymsFailure) {
    const attempts = Number(state.enrichment_offsets[STAGE2_SYNONYMS_RETRY_KEY] ?? 0) + 1;
    if (attempts < 3) {
      state.enrichment_offsets[STAGE2_SYNONYMS_RETRY_KEY] = attempts;
      state.last_error = `stage2 synonyms: ${synonymsFailure}`.slice(0, 500);
      await saveState(state);
      return { job_id: jobId, stage: state.stage, step: 'stage2-synonyms', classification: 'retryable_error',
        reason: synonymsFailure, attempts };
    }
    await updateJobStatus(jobId, 'processing', {
      stage2_synonyms_at: new Date().toISOString(),
      stage2_synonyms: { ok: false, error: synonymsFailure.slice(0, 500), attempts },
    });
  }
  delete state.enrichment_offsets[STAGE2_SYNONYMS_RETRY_KEY];
  state.enrichment_offsets[STAGE2_KEY] = 1;
  if (!synonymsFailure) state.enrichment_offsets[STAGE2_SCOPE_FROZEN_KEY] = 1;
  state.enrichment_offsets[STAGE2_STARTED_KEY] = Date.now();
  const offsets = state.enrichment_offsets;
  if (offsets[ORCHESTRATOR_LIGHT_KEY]) offsets.stage1_orchestrator_light_mode = 1;
  if (offsets[ORCHESTRATOR_SKIPPED_KEY] || offsets[ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY]) offsets.stage1_orchestrator_skipped = 1;
  delete offsets[ORCHESTRATOR_LIGHT_KEY];
  delete offsets[ORCHESTRATOR_SKIPPED_KEY];
  delete offsets[ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY];
  delete offsets[ORCHESTRATOR_RETRY_KEY];
  clearInfraWait(offsets); // C-1204-02: stage 2 starts with its own wait budget
  resetChainsForStage2(state);
  await saveState(state);
  return { job_id: jobId, stage: state.stage, step: 'stage2-start', classification: 'success',
    stage1_completed: true, stage1_end_reason: reason, stage2_synonyms: stage2Synonyms };
}

async function checkpointSourceWait(jobId:string,state:SupervisorState,data:any):Promise<Record<string,unknown>> {
  const until=Date.parse(String(data.retry_at??''));
  if(data.reason==='source_quota')state.enrichment_offsets.__source_wait_until_ms_v1=Number.isFinite(until)?Math.max(Date.now()+100,until):Date.now()+2000;
  state.last_error=null;await saveState(state);
  return {job_id:jobId,stage:state.stage,step:'source-checkpoint',classification:'success',source_deferred:true,
    budget_exhausted:data.reason==='time_budget',orchestrator_incomplete:state.stage==='orchestrator',
    retry_after_cooldown:data.reason==='source_quota',retry_at:data.retry_at??null};
}

// C-1204-02: jobs that started this step inside an infrastructure wait; a successful step ends the wait.

// C-1207-18: whether the next step of this job is the long continuation step: the job is in the AI expression chain and
// some of its items wait for a review continuation. A read error means "no": the ordinary step runs.
async function nextStepIsLong(jobId: string): Promise<boolean> {
  try {
    const state = await loadState(jobId);
    if (state.stage !== 'enrichment' || ENRICHMENT_CHAINS[state.enrichment_chain_index] !== 'expression_ai_fallback') return false;
    const { data, error } = await supabase.rpc('d10_job_open_review_continuations_v1', { p_job_id: jobId });
    if (error) { console.warn('pipeline-supervisor: continuation probe failed', jobId, safeStringify(error)); return false; }
    return Array.isArray(data) && data.length > 0;
  } catch (e) { console.warn('pipeline-supervisor: continuation probe failed', jobId, safeStringify(e)); return false; }
}

async function processOneStep(jobId: string): Promise<Record<string, unknown>> {
  const run = currentRun(jobId);
  if (run) run.infraWait = false;
  const result = await processOneStepInner(jobId);
  if (run?.infraWait && result?.classification === 'success' && result?.infra_wait !== true) {
    try {
      const fresh = await loadState(jobId);
      if (clearInfraWait(fresh.enrichment_offsets)) await saveState(fresh);
    } catch (clearError) {
      console.warn('[infra-wait] clear failed', jobId, safeStringify(clearError));
    }
  }
  if (run) run.infraWait = false;
  return result;
}

async function processOneStepInner(jobId: string): Promise<Record<string, unknown>> {
  const state = await loadState(jobId);
  const infraUntil = state.enrichment_offsets[INFRA_WAIT_UNTIL_KEY] ?? 0;
  if (infraUntil > Date.now()) {
    return { job_id: jobId, stage: state.stage, classification: 'success', retry_after_cooldown: true,
      infra_wait: true, retry_at: new Date(infraUntil).toISOString() };
  }
  if (state.enrichment_offsets[INFRA_WAIT_SINCE_KEY] !== undefined) { const run = currentRun(jobId); if (run) run.infraWait = true; }
  const sourceWait = state.enrichment_offsets.__source_wait_until_ms_v1 ?? 0;
  if (sourceWait > Date.now()) return {job_id:jobId,stage:state.stage,classification:'success',retry_after_cooldown:true,source_deferred:true,retry_at:new Date(sourceWait).toISOString()};
  delete state.enrichment_offsets.__source_wait_until_ms_v1;

  if (state.stage === 'done' || state.stage === 'needs_manual_review') {
    return {
      job_id: jobId,
      stage: state.stage,
      action: 'skipped',
      reason: 'already terminal',
    };
  }

  if (state.stage === 'orchestrator') {
    const result = await callWorker('job-orchestrator', {
      job_id: jobId,
      // C-1123-11 (query 660: orchestrator steps with source checks took 42-47 s): the orchestrator does its own work
      // after the source checks, so it gets 32 s (was 37 s) to stay inside the 45 s worker wait
      deadline_at: new Date(Date.now() + 32000).toISOString(),
      // C-1114-03: in stage 1 the family step waits for stage 2
      ...(state.enrichment_offsets[FAMILY_INJECTION_SKIPPED_KEY] === 1 ||
          state.enrichment_offsets[ORCHESTRATOR_LIGHT_KEY] === 1 ||
          state.enrichment_offsets[STAGE2_KEY] !== 1
        ? { skip_family_injection: true } : {}),
      ...(state.enrichment_offsets[ORCHESTRATOR_LIGHT_KEY] === 1
        ? { skip_homograph_cards: true } : {}),
    });
    if (result.data?.source_deferred === true) return await checkpointSourceWait(jobId,state,result.data);
    const classification = classifyWorkerResult(result);

    if (classification === 'permanent_error' || classification === 'blocked_manual_review') {
      return await exhaustOrchestrator(jobId, state, safeStringify(result.data ?? result.network_error));
    }

    if (classification === 'retryable_error') {
      const failure = safeStringify(result.data ?? result.network_error);
      // C-1204-02: the infrastructure does not answer -> wait, the attempt is not counted
      if (isInfraFailure(result)) {
        const waiting = await infraWait(jobId, state, 'job-orchestrator', failure);
        if (waiting) return waiting;
        return await exhaustOrchestrator(jobId, state, `infrastructure wait limit reached: ${failure}`);
      }
      const attempts = (state.enrichment_offsets[ORCHESTRATOR_RETRY_KEY] ?? 0) + 1;
      state.enrichment_offsets[ORCHESTRATOR_RETRY_KEY] = attempts;
      state.last_error = failure;
      await saveState(state);

      if (attempts >= MAX_ORCHESTRATOR_ATTEMPTS) {
        return await exhaustOrchestrator(jobId, state, state.last_error ?? 'orchestrator failed');
      }

      return {
        job_id: jobId,
        stage: state.stage,
        step: 'job-orchestrator',
        classification,
        detail: result.network_error ?? result.data,
      };
    }

    delete state.enrichment_offsets[ORCHESTRATOR_RETRY_KEY];

    const firstJobResult = result.data?.processed_jobs?.[0];

    const orchestratorSkipped = firstJobResult?.action === 'skipped';

    if (orchestratorSkipped) {
      if (firstJobResult?.reason === 'no unpromoted items') {
        // The orchestrator may mark the legacy job done after its last
        // promotion page. Done items still need every enrichment chain and
        // the job-scoped expression admission at audit offset zero.
        // D10 27.10.2026: a waiting surface probe is unfinished work too
        const remaining = await countItemsAtStage(jobId, 'source_checks') +
          await countItemsAtStage(jobId, 'surface_probe');
        if (remaining === 0) {
          const promoted = await countItemsAtStage(jobId, 'semantic_audit');
          const enrichmentPending = await checkEnrichmentPending(jobId);
          state.stage = promoted > 0 || enrichmentPending ? 'enrichment' : 'audit';
          state.last_error = null;
          await saveState(state);
          return {
            job_id: jobId,
            stage: state.stage,
            step: 'job-orchestrator',
            classification: 'success',
            recovered_done_job: true,
            promoted_items: promoted,
          };
        }
      }
      state.last_error = null;
      await saveState(state); // In-flight lock or new source checks: retry.

      return {
        job_id: jobId,
        stage: state.stage,
        step: 'job-orchestrator',
        classification: 'success',
        orchestrator_skipped: true,
        reason: firstJobResult?.reason,
        note: 'orchestrator stage will retry on the next tick',
      };
    }

    const orchestratorIncomplete = Boolean(firstJobResult?.orchestrator_incomplete);

    if (orchestratorIncomplete) {
      if (firstJobResult?.family_injection_error) {
        // C-1204-02: an infrastructure failure of the family step waits, the attempt is not counted
        if (isInfraText(safeStringify(firstJobResult.family_injection_error))) {
          const waiting = await infraWait(jobId, state, 'job-orchestrator/family-injection',
            safeStringify(firstJobResult.family_injection_error));
          if (waiting) return waiting;
        }
        // Family injection failed: retry it; after 3 failures continue the
        // job without new family members (listed in the final report).
        const failures = (state.enrichment_offsets[FAMILY_INJECTION_FAILURE_KEY] ?? 0) + 1;
        state.enrichment_offsets[FAMILY_INJECTION_FAILURE_KEY] = failures;
        state.last_error = `family injection failed (${failures}/${MAX_FAMILY_INJECTION_FAILURES}): ${firstJobResult.family_injection_error}`;
        const skip = failures >= MAX_FAMILY_INJECTION_FAILURES;
        if (skip) {
          delete state.enrichment_offsets[FAMILY_INJECTION_FAILURE_KEY];
          state.enrichment_offsets[FAMILY_INJECTION_SKIPPED_KEY] = 1;
        }
        await saveState(state);
        return {
          job_id: jobId,
          stage: state.stage,
          step: 'job-orchestrator/family-injection',
          classification: skip ? 'success' : 'retryable_error',
          family_injection_skipped: skip,
          detail: firstJobResult.family_injection_error,
        };
      }
      if (firstJobResult?.promotion_stalled !== true) {
        delete state.enrichment_offsets[PROMOTION_STALL_KEY];
      }
      if (firstJobResult?.promotion_stalled === true) {
        // Promotion made no progress. Retry on the next ticks; after 3
        // consecutive stalls close only the page promotion keeps selecting
        // (all its source checks are finished) and continue with the rest.
        const stalls = (state.enrichment_offsets[PROMOTION_STALL_KEY] ?? 0) + 1;
        state.enrichment_offsets[PROMOTION_STALL_KEY] = stalls;
        if (stalls < MAX_PROMOTION_STALLS) {
          state.last_error = `promotion made no progress (${stalls}/${MAX_PROMOTION_STALLS}) with ${Number(firstJobResult?.promotion_remaining ?? 0)} items remaining`;
          await saveState(state);
          return {
            job_id: jobId,
            stage: state.stage,
            step: 'job-orchestrator',
            classification: 'retryable_error',
            promotion_stalls: stalls,
            promotion_remaining: firstJobResult?.promotion_remaining,
          };
        }
        const { data: closed, error: closeError } = await supabase.rpc(
          'd10_fail_stalled_promotion_items_v1',
          { p_job_id: jobId, p_limit: PROMOTION_PAGE_LIMIT },
        );
        if (!closeError && closed?.ok === true && Number.isInteger(closed?.marked)) {
          delete state.enrichment_offsets[PROMOTION_STALL_KEY];
          if (closed.marked > 0) {
            state.enrichment_offsets[PROMOTION_FAILED_KEY] =
              (state.enrichment_offsets[PROMOTION_FAILED_KEY] ?? 0) + closed.marked;
          }
          state.last_error = closed.marked > 0
            ? `${closed.marked} items could not be promoted; job continues with the rest`
            : `promotion stalled: ${safeStringify(closed.reason ?? 'nothing to close')}`;
          await saveState(state);
          return {
            job_id: jobId,
            stage: state.stage,
            step: 'job-orchestrator/promotion-failed-items',
            classification: 'success',
            promotion_failed_items: closed.items,
          };
        }
        // The stalled page could not be closed: skip the orchestrator stage
        // (D10_job_continuity_v2); the unpromoted items are listed as problems.
        return await exhaustOrchestrator(jobId, state,
          `promotion page made no progress with ${Number(firstJobResult?.promotion_remaining ?? 0)} items remaining; closing it failed: ${safeStringify(closeError ?? closed)}`);
      }
      state.last_error = null;
      await saveState(state);

      return {
        job_id: jobId,
        stage: state.stage,
        step: 'job-orchestrator',
        classification: 'success',
        orchestrator_incomplete: true,
        source_checks_remaining: firstJobResult?.source_checks_remaining,
        note: 'large batch, retrying orchestrator stage on next tick',
      };
    }

    const enrichmentPending = await checkEnrichmentPending(jobId);

    state.stage = enrichmentPending ? 'enrichment' : 'audit';
    state.last_error = null;
    await saveState(state);

    return {
      job_id: jobId,
      stage: state.stage,
      step: 'job-orchestrator',
      classification: 'success',
    };
  }

  if (state.stage === 'enrichment') {
    // Color admission uses exact own-article evidence before any unrelated
    // enrichment/forms failure can stop the job. The existing audit pass is
    // retained as a final idempotent check.
    const preAdmissionKey = '__d10_pre_enrichment_admission_page_v1';
    const preAdmissionDone = '__d10_pre_enrichment_admission_done_v1';
    const preAdmissionRetry = '__d10_pre_enrichment_admission_retry_v1';
    async function failPreAdmission(step: string, detail: unknown, pageOffset: number) {
      const attempts = (state.enrichment_offsets[preAdmissionRetry] ?? 0) + 1;
      state.enrichment_offsets[preAdmissionRetry] = attempts;
      state.last_error = `${step}: ${safeStringify(detail)}`;
      if (attempts >= MAX_AUDIT_ATTEMPTS) {
        // Skip only this admission page and continue with the next one; the
        // skipped page is listed in the final report. The audit stage runs
        // the same admission again as its final idempotent check.
        delete state.enrichment_offsets[preAdmissionRetry];
        state.enrichment_offsets[`${PRE_ADMISSION_SKIPPED_PREFIX}${pageOffset}`] = 1;
        state.enrichment_offsets[preAdmissionKey] = pageOffset + ADMISSION_PAGE_LIMIT;
        const total = await countJobItems(jobId);
        if (total !== null && pageOffset + ADMISSION_PAGE_LIMIT >= total) {
          state.enrichment_offsets[preAdmissionDone] = 1;
        }
      }
      await saveState(state);
      return {job_id:jobId,stage:state.stage,step,
        classification: attempts >= MAX_AUDIT_ATTEMPTS
          ? 'success' : 'retryable_error',
        skipped_page: attempts >= MAX_AUDIT_ATTEMPTS ? pageOffset : undefined,
        detail:state.last_error};
    }

    if (state.enrichment_offsets[preAdmissionDone] !== 1) {
      const pageOffset = state.enrichment_offsets[preAdmissionKey] ?? 0;
      const {data: projection,error: projectionError} = await supabase.rpc(
        'd10_project_expression_own_article_page_v1', {
          p_job_id: jobId, p_offset: pageOffset, p_limit: ADMISSION_PAGE_LIMIT,
        });
      if (projectionError || projection?.ok !== true) {
        return await failPreAdmission('pre-enrichment-projection', projectionError ?? projection, pageOffset);
      }
      const {data: page,error: pageError} = await supabase.rpc(
        'd10_admit_own_article_job_expressions_page_v2', {
          p_job_id: jobId, p_offset: pageOffset, p_limit: ADMISSION_PAGE_LIMIT,
        });
      if (pageError || page?.ok !== true ||
          !Number.isInteger(page?.next_offset) || page.next_offset < pageOffset ||
          (page.has_more && page.next_offset === pageOffset)) {
        return await failPreAdmission('pre-enrichment-admission', pageError ?? page, pageOffset);
      }
      delete state.enrichment_offsets[preAdmissionRetry];
      state.enrichment_offsets[preAdmissionKey] = page.next_offset;
      if (!page.has_more) state.enrichment_offsets[preAdmissionDone] = 1;
      state.last_error = null;
      await saveState(state);
      return {job_id:jobId,stage:state.stage,step:'pre-enrichment-admission',
        classification:'success',admitted:page.admitted,next_offset:page.next_offset};
    }
    if (state.enrichment_chain_index >= ENRICHMENT_CHAINS.length) {
      // D10_job_continuity_v2: lexemes without official forms are listed in the
      // final report; the job always continues to the audit.
      state.stage = 'audit';
      state.last_error = null;
      await saveState(state);
      return { job_id: jobId, stage: state.stage, classification: 'success' };
    }
    const chain: Chain = ENRICHMENT_CHAINS[state.enrichment_chain_index];
    const offset = state.enrichment_offsets[chain] ?? 0;

    // ДОБАВЛЕНО (05.08.2026): точечно больший limit для двух AI-цепочек —
    // см. комментарий у AI_FALLBACK_BATCH_LIMIT/AI_FALLBACK_CHAINS выше.
    // D10 12.11.2026 (agreed): clamped to the page size the worker really
    // processes, so a skipped page moves the offset by that page, not by 20
    // (AI chains: worker page 8 / 16 -> 12 / 4 items were skipped unseen).
    const effectiveLimit = enrichmentWorkerPageLimit(chain, AI_FALLBACK_CHAINS.has(chain) ? AI_FALLBACK_BATCH_LIMIT
      : FAST_DICTIONARY_CHAINS.has(chain) ? FAST_DICTIONARY_BATCH_LIMIT
      : chain === 'naob' ? NAOB_BATCH_LIMIT
      : chain === 'lexin_example_translation' ? LEXIN_EXAMPLE_BATCH_LIMIT : BATCH_LIMIT);
    const pageRetryKey = networkRetryKey(chain, offset);

    // A page that cannot be processed at all (worker crash, page load error,
    // repeated timeout, a response without the residue contract) is skipped
    // after its attempts; the next page and the next chains continue. The
    // skipped page is listed in the final report.
    // C-1207-05: the end of a chain's pages is checked against the per-item journal (chainCoverageStep): items of the
    // chain's set without a final outcome -> one more pass from the first page, then CHAIN_NOT_REACHED per item. A read
    // error of the check never completes the chain (the step is retried).
    async function chainEndByJournal(): Promise<{ kind: 'complete' | 'closed' } | { kind: 'sweep'; uncovered: number } |
      { kind: 'error'; detail: string }> {
      const { data, error } = await supabase.rpc('d10_chain_uncovered_items_v1', { p_job_id: jobId, p_chain: chain });
      const uncovered = Number((data as any)?.uncovered);
      if (error || !Number.isSafeInteger(uncovered) || uncovered < 0) {
        return { kind: 'error', detail: safeStringify(error ?? data).slice(0, 500) };
      }
      const sweepKey = `${COVERAGE_SWEEP_PREFIX}${chain}`;
      const sweeps = Number(state.enrichment_offsets[sweepKey] ?? 0);
      const step = chainCoverageStep(uncovered, sweeps);
      if (step === 'sweep') {
        state.enrichment_offsets[sweepKey] = sweeps + 1;
        state.enrichment_offsets[chain] = 0;
        return { kind: 'sweep', uncovered };
      }
      if (step === 'close_uncovered') {
        const { error: closeError } = await supabase.rpc('d10_close_uncovered_chain_items_v1', { p_job_id: jobId, p_chain: chain });
        if (closeError) return { kind: 'error', detail: safeStringify(closeError).slice(0, 500) };
        return { kind: 'closed' };
      }
      return { kind: 'complete' };
    }
    // the chain is at the end of its pages: move on only when the journal says every item of its set has an outcome
    // advanceStage false keeps the stage as the caller had it (the skipped-page path: the next tick runs the end checks)
    async function endOfChain(advanceStage = true): Promise<Record<string, unknown> | null> {
      const end = await chainEndByJournal();
      if (end.kind === 'error') {
        state.last_error = `enrichment[${chain}] coverage check failed: ${end.detail}`;
        await saveState(state);
        return { job_id: jobId, stage: state.stage, step: `enrichment[${chain}]`, classification: 'retryable_error',
          detail: state.last_error };
      }
      if (end.kind === 'sweep') {
        state.last_error = null;
        await saveState(state);
        return { job_id: jobId, stage: state.stage, step: `enrichment[${chain}]`, classification: 'success',
          coverage_sweep: true, uncovered: end.uncovered };
      }
      state.enrichment_chain_index++;
      if (advanceStage && state.enrichment_chain_index >= ENRICHMENT_CHAINS.length) state.stage = 'audit';
      return null;
    }

    async function skipEnrichmentPage(reason: string) {
      state.enrichment_offsets[`${SKIPPED_PAGE_PREFIX}${chain}__${offset}`] = effectiveLimit;
      delete state.enrichment_offsets[pageRetryKey];
      const nextOffset = offset + effectiveLimit;
      state.enrichment_offsets[chain] = nextOffset;
      const total = await countJobItems(jobId);
      // C-1207-05: the items of the skipped page get their own outcome at the end of the chain (coverage check)
      if (total !== null && nextOffset >= total) {
        const held = await endOfChain(false);
        if (held) return held;
      }
      // The stage stays 'enrichment': the next tick runs the end-of-chains
      // checks (missing official forms, audit).
      state.last_error = `enrichment[${chain}] page ${offset} skipped: ${reason}`;
      await saveState(state);
      return { job_id: jobId, stage: state.stage, step: `enrichment[${chain}]`,
        classification: 'success', skipped_page: offset, detail: state.last_error };
    }

    // C-1207-18: the long continuation step - the batch worker reviews the items that wait for a continuation with the
    // 60 s window (one call each, two at a time) next to the ordinary parts of the page; this call waits for it
    const longStep = chain === 'expression_ai_fallback' && currentRun(jobId)?.longStep === true;
    const result = await callWorker('job-enrichment-batch-worker', {
      job_id: jobId,
      chain,
      offset,
      limit: effectiveLimit,
      ...(longStep ? { continuation_window_ms: CONTINUATION_WINDOW_MS } : {}),
      // C-1123-09: ordbokene too (query 659: max 48 s); its worker takes the deadline through sourceHandler
      ...(['naob','naob_synonyms','forms','ordbokene'].includes(chain)
        ? {deadline_at:new Date(Date.now()+37000).toISOString()} : {}),
    }, longStep ? LONG_STEP_TIMEOUT_MS : WORKER_TIMEOUT_MS);

    if (result.data?.source_deferred === true) return await checkpointSourceWait(jobId,state,result.data);

    // Strict page contract (_shared/d10-enrichment-page-contract.ts): the
    // worker keeps this chain on the same stable page until every item is
    // terminal (done / no_data / failed in the per-item ledger). Each call
    // sends only the unresolved remainder of the page to the source workers;
    // successful items are never sent again. A failed item stays failed in
    // this chain only and still enters the next chains (decision 12.10.2026).
    // Residue counts must be non-negative integers for this chain and offset;
    // null / missing / foreign answers are invalid and never advance the page.
    const verdict = evaluateEnrichmentPage(result.data, {
      chain, offset, networkError: result.network_error ?? null,
    });
    if (verdict.kind === 'residue_waiting') {
      delete state.enrichment_offsets[pageRetryKey];
      state.last_error = null;
      await saveState(state);
      // D10 12.11.2026 (finding 2): keep the first error text of this call in
      // the step log, so a wait shows its cause (ceb88be2: the cause was lost).
      const firstError = Array.isArray(result.data?.errors) ? result.data.errors[0] : null;
      const errorSample = firstError == null ? null : safeStringify(
        firstError?.data?.error ?? firstError?.error ?? firstError?.data ?? firstError).slice(0, 300);
      // C-1207-18: after a long continuation step the rest of the page waits only for the ordinary step - it goes on at
      // once (the long items themselves are not due again before their retry time, so this never loops on them)
      if (longStep && longStepContinues(result.data)) {
        return { job_id: jobId, stage: state.stage, step: `enrichment[${chain}]`, classification: 'success',
          long_step: result.data?.long_step, residue_waiting: verdict.waiting, error_sample: errorSample };
      }
      return { job_id: jobId, stage: state.stage, step: `enrichment[${chain}]`,
        classification: 'retryable_error', residue_waiting: verdict.waiting,
        retry_after_cooldown: true, error_sample: errorSample, ...(longStep ? { long_step: result.data?.long_step ?? null } : {}) };
    }
    if (verdict.kind === 'page_done' && verdict.failed > 0) {
      state.enrichment_offsets[`${FAILED_PAGE_PREFIX}${chain}__${offset}`] = verdict.failed;
    }

    // A missing official article is an honest no-forms outcome, not a
    // transport failure. Visit the other pages before reporting the job as
    // incomplete; never fabricate forms or mark the job completed.
    const formErrors = Array.isArray(result.data?.errors) ? result.data.errors : [];
    const processedForms = Number(result.data?.processed);
    const missingOnly = verdict.kind === 'page_done' && chain === 'forms' && !result.network_error &&
      processedForms > 0 && Number(result.data?.failed) === formErrors.length &&
      formErrors.length > 0 && Number(result.data?.retryable) === 0 &&
      result.data?.permanent === formErrors.length &&
      (result.data?.has_more === true || result.data?.has_more === false) &&
      (result.data?.has_more === false ||
        (Number.isSafeInteger(result.data?.next_offset) && result.data.next_offset > offset)) &&
      formErrors.every((item: any) => item?.status === 'not_found' &&
        item?.persisted === false &&
        item?.articleProjection?.status === 'no_source_article' &&
        Array.isArray(item?.articleIds) && item.articleIds.length === 0 &&
        typeof item?.lexemeId === 'string');

    if (missingOnly) {
      delete state.enrichment_offsets[pageRetryKey];
      state.enrichment_offsets[chain] = result.data.has_more
        ? result.data.next_offset : offset + processedForms;
      if (!result.data.has_more) {
        const held = await endOfChain();
        if (held) return held;
      }
      state.stage = state.enrichment_chain_index >= ENRICHMENT_CHAINS.length ? 'audit' : 'enrichment';
      state.last_error = null;
      await saveState(state);
      return { job_id: jobId, stage: state.stage, step: 'enrichment[forms]',
        classification: 'success',
        no_official_article: formErrors.length, next_offset: state.enrichment_offsets[chain] };
    }

    if (verdict.kind === 'invalid') {
      // Not a valid page result: worker crash, page load error, timeout, or an
      // answer that breaks the page contract. Retry the same page; after
      // MAX_NETWORK_PAGE_ATTEMPTS skip only this page. Explicit exception to
      // the per-item guarantee: when the whole page cannot be loaded or
      // processed, no item of it can be attributed, so the page is reported
      // as skipped. Item-level errors never reach this branch: the worker
      // records them in the ledger (single source calls per item, aggregate
      // calls shrink their batch on retry down to single items).
      const reason = `${verdict.reason}; ${safeStringify(result.data ?? result.network_error).slice(0, 1500)}`;
      // C-1204-02: the infrastructure does not answer -> wait, the page attempt is not counted
      if (isInfraFailure(result)) {
        const waiting = await infraWait(jobId, state, `enrichment[${chain}]`, reason);
        if (waiting) return waiting;
        return await skipEnrichmentPage(`infrastructure wait limit reached: ${reason}`);
      }
      const prior = state.enrichment_offsets[pageRetryKey] ?? 0;
      const attempts = prior + 1;
      state.enrichment_offsets[pageRetryKey] = attempts;
      if (enrichmentPageStep(verdict, prior, MAX_NETWORK_PAGE_ATTEMPTS) === 'skip_page') {
        return await skipEnrichmentPage(`${attempts} page attempts failed: ${reason}`);
      }
      state.last_error = `enrichment[${chain}] page ${offset} attempt ${attempts}/${MAX_NETWORK_PAGE_ATTEMPTS}: ${reason}`;
      await saveState(state);
      return { job_id: jobId, stage: state.stage, step: `enrichment[${chain}]`,
        classification: 'retryable_error', page_attempts: attempts, detail: reason };
    }

    delete state.enrichment_offsets[pageRetryKey];

    const hasMore = verdict.hasMore;
    const nextOffset = verdict.nextOffset ?? offset;

    state.enrichment_offsets[chain] = hasMore ? nextOffset : nextOffset || offset;
    state.last_error = null;

    if (!hasMore) {
      // C-1207-05: complete only by the journal (D10_job_continuity_v2: after the last chain always on to the audit)
      const held = await endOfChain();
      if (held) return held;
    }

    await saveState(state);

    return {
      job_id: jobId,
      stage: state.stage,
      step: `enrichment[${chain}]`,
      classification: 'success',
      processed: result.data?.processed,
      successful: result.data?.successful,
      failed: result.data?.failed,
      has_more_this_chain: hasMore,
      chain_done: !hasMore,
    };
  }

  if (state.stage === 'audit') {
    // C-1122-11: clear a legacy resolver-wait checkpoint without reopening the chains
    if (state.enrichment_offsets[STAGE2_RESOLVER_WAIT_KEY] === 1) {
      const hold = await stage2ResolverHold(jobId, state);
      if (hold) return hold;
    }
    const previousLastError = state.last_error;

    // Admission pages are stable slices of promoted expression IDs. Updating
    // is_learning_lexeme does not change their order or page membership.
    if (state.audit_offset === 0 &&
        state.enrichment_offsets[ADMISSION_COMPLETE_KEY] !== 1) {
      const admissionKey = auditRetryKey('admission', 0);
      const pageOffset = state.enrichment_offsets[ADMISSION_PAGE_KEY] ?? 0;
      const rootOffset = state.enrichment_offsets[ADMISSION_ROOT_KEY];
      if (rootOffset === undefined) {
        // Only this job's exact expression source checks may establish the
        // article identity of an expression lexeme. Projection is idempotent
        // and runs before the existing guarded admission page.
        const { data: projection, error: projectionError } = await supabase.rpc(
          'd10_project_expression_own_article_page_v1', {
            p_job_id: jobId, p_offset: pageOffset,
            p_limit: ADMISSION_PAGE_LIMIT,
          },
        );
        if (projectionError || projection?.ok !== true) {
          const attempts = (state.enrichment_offsets[admissionKey] ?? 0) + 1;
          state.enrichment_offsets[admissionKey] = attempts;
          state.last_error = `expression identity projection ${pageOffset} failed: ${safeStringify(projectionError ?? projection)}`;
          // D10_job_continuity_v2: after the attempts the admission step is skipped
          const skipped = attempts >= MAX_AUDIT_ATTEMPTS;
          if (skipped) {
            state.enrichment_offsets[`${AUDIT_SKIPPED_PREFIX}expression-own-article-projection`] = 1;
            state.enrichment_offsets[ADMISSION_COMPLETE_KEY] = 1;
            delete state.enrichment_offsets[admissionKey];
            delete state.enrichment_offsets[ADMISSION_PAGE_KEY];
            delete state.enrichment_offsets[ADMISSION_ROOT_KEY];
          }
          await saveState(state);
          return { job_id: jobId, stage: state.stage,
            step: 'expression-own-article-projection',
            classification: skipped ? 'success' : 'retryable_error',
            ...(skipped ? { skipped: true, detail: state.last_error } : {}) };
        }
        const { data: page, error: pageError } = await supabase.rpc(
          'd10_admit_own_article_job_expressions_page_v2', {
            p_job_id: jobId, p_offset: pageOffset,
            p_limit: ADMISSION_PAGE_LIMIT,
          },
        );
        if (pageError || page?.ok !== true ||
            !Number.isInteger(page?.next_offset) ||
            page.next_offset < pageOffset ||
            (page.has_more && page.next_offset === pageOffset)) {
          const attempts = (state.enrichment_offsets[admissionKey] ?? 0) + 1;
          state.enrichment_offsets[admissionKey] = attempts;
          state.last_error = `expression admission page ${pageOffset} failed: ${safeStringify(pageError ?? page)}`;
          if (attempts >= MAX_AUDIT_ATTEMPTS) {
            state.enrichment_offsets[`${AUDIT_SKIPPED_PREFIX}expression-admission-page`] = 1;
            state.enrichment_offsets[ADMISSION_COMPLETE_KEY] = 1;
            delete state.enrichment_offsets[admissionKey];
            delete state.enrichment_offsets[ADMISSION_PAGE_KEY];
            delete state.enrichment_offsets[ADMISSION_ROOT_KEY];
            await saveState(state);
            return { job_id: jobId, stage: state.stage, step: 'expression-admission-page',
              classification: 'success', skipped: true, detail: state.last_error };
          }
          await saveState(state);
          return { job_id: jobId, stage: state.stage, step: 'expression-admission-page',
            classification: 'retryable_error', detail: state.last_error };
        }
        delete state.enrichment_offsets[admissionKey];
        state.enrichment_offsets[ADMISSION_PAGE_KEY] = page.next_offset;
        if (page.has_more) {
          state.last_error = null;
          await saveState(state);
          return { job_id: jobId, stage: state.stage, step: 'expression-admission-page',
            classification: 'success', admitted: page.admitted,
            next_offset: page.next_offset };
        }
        state.enrichment_offsets[ADMISSION_ROOT_KEY] = 0;
        await saveState(state);
      }

      const nextRoot = state.enrichment_offsets[ADMISSION_ROOT_KEY] ?? 0;
      const { data: root, error: rootError } = await supabase.rpc(
        'refresh_verified_job_expression_root_page_v1', {
          p_job_id: jobId, p_offset: nextRoot,
        },
      );
      if (rootError || root?.ok !== true ||
          root?.next_offset !== nextRoot + 1) {
        const attempts = (state.enrichment_offsets[admissionKey] ?? 0) + 1;
        state.enrichment_offsets[admissionKey] = attempts;
        state.last_error = `expression root refresh ${nextRoot} failed: ${safeStringify(rootError ?? root)}`;
        if (attempts >= MAX_AUDIT_ATTEMPTS) {
          state.enrichment_offsets[`${AUDIT_SKIPPED_PREFIX}expression-root-refresh`] = 1;
          state.enrichment_offsets[ADMISSION_COMPLETE_KEY] = 1;
          delete state.enrichment_offsets[admissionKey];
          delete state.enrichment_offsets[ADMISSION_PAGE_KEY];
          delete state.enrichment_offsets[ADMISSION_ROOT_KEY];
          await saveState(state);
          return { job_id: jobId, stage: state.stage, step: 'expression-root-refresh',
            classification: 'success', skipped: true, detail: state.last_error };
        }
        await saveState(state);
        return { job_id: jobId, stage: state.stage, step: 'expression-root-refresh',
          classification: 'retryable_error', detail: state.last_error };
      }
      delete state.enrichment_offsets[admissionKey];
      state.enrichment_offsets[ADMISSION_ROOT_KEY] = root.next_offset;
      state.last_error = null;
      if (root.has_more) {
        await saveState(state);
        return { job_id: jobId, stage: state.stage, step: 'expression-root-refresh',
          classification: 'success', next_offset: root.next_offset };
      }
      delete state.enrichment_offsets[ADMISSION_PAGE_KEY];
      delete state.enrichment_offsets[ADMISSION_ROOT_KEY];
      state.enrichment_offsets[ADMISSION_COMPLETE_KEY] = 1;
      await saveState(state);
    }

    const result = await callWorker('job-completion-auditor', {
      job_id: jobId,
      heal: true,
      // D10 27.10.2026: 3 -> 10 (the auditor accepts up to 18; one heal call per page)
      limit: AUDIT_PAGE_LIMIT,
      offset: state.audit_offset,
    });

    if (result.data?.source_deferred === true) return await checkpointSourceWait(jobId,state,result.data);
    const classification = classifyWorkerResult(result);

    if (classification === 'permanent_error' || classification === 'blocked_manual_review') {
      // D10_job_continuity_v2: the completion audit is skipped, the job ends
      // 'completed' with the problem list
      state.enrichment_offsets[`${AUDIT_SKIPPED_PREFIX}job-completion-auditor`] = 1;
      const stage2 = await startStage2IfDue(jobId, state, 'audit_skipped');
      if (stage2) return stage2;
      return await finishJobWithProblems(jobId, state, {
        audit_skipped_detail: safeStringify(result.data ?? result.network_error).slice(0, 1500),
      });
    }

    if (classification === 'retryable_error' && isInfraFailure(result)) {
      // C-1204-02: the infrastructure does not answer -> wait, the audit attempt is not counted
      const waiting = await infraWait(jobId, state, 'job-completion-auditor',
        safeStringify(result.data ?? result.network_error));
      if (waiting) return waiting;
    }

    if (classification === 'retryable_error') {
      const key = auditRetryKey('completion', state.audit_offset);
      const attempts = (state.enrichment_offsets[key] ?? 0) + 1;
      state.enrichment_offsets[key] = attempts;
      state.last_error = safeStringify(result.data ?? result.network_error);
      await saveState(state);

      if (attempts >= MAX_AUDIT_ATTEMPTS) {
        delete state.enrichment_offsets[key];
        state.enrichment_offsets[`${AUDIT_SKIPPED_PREFIX}job-completion-auditor`] = 1;
        const stage2 = await startStage2IfDue(jobId, state, 'audit_skipped');
        if (stage2) return stage2;
        return await finishJobWithProblems(jobId, state, {
          audit_skipped_detail: String(state.last_error ?? '').slice(0, 1500),
        });
      }

      return {
        job_id: jobId,
        stage: state.stage,
        step: 'job-completion-auditor',
        classification,
        detail: result.network_error ?? result.data,
      };
    }

    delete state.enrichment_offsets[auditRetryKey('completion', state.audit_offset)];
    // C-1207-16: items of this page without a final AI chain outcome, summed over the pages of this audit pass
    state.enrichment_offsets[AI_CHAIN_REQUIRED_KEY] = (state.audit_offset === 0 ? 0 : Number(state.enrichment_offsets[AI_CHAIN_REQUIRED_KEY] ?? 0)) +
      Math.max(0, Number(result.data?.ai_chain_required_items ?? 0) || 0);

    const hasMore = Boolean(result.data?.has_more);
    const nextOffset = Number(result.data?.next_offset ?? state.audit_offset);

    state.audit_offset = hasMore ? nextOffset : state.audit_offset;
    state.last_error = null;

    if (!hasMore) {
      // ДОБАВЛЕНО (07.08.2026): job-completion-auditor теперь явно
      // сообщает, остались ли items, вообще не дошедшие до промоушена
      // (audit их физически не видит своим обычным запросом — см.
      // комментарий в job-completion-auditor/index.ts,
      // countUnpromotedItems). Если такие есть, audit-цикл не может их
      // починить сам — им нужен runLexicalWorker/
      // promote_verification_results_for_job, то есть стадия
      // 'orchestrator', не 'audit' и не 'done'.
      const unpromotedRemaining = Number(result.data?.unpromoted_items_remaining ?? 0);

      // C-1201-15: after a skipped orchestrator stage (HTTP 500 of the promotion, job 5bd9b367) items left in
      // source checks get ONE more orchestrator round; if it is skipped again, the job finishes with them listed
      // as not processed (get_job_problem_items_v2) and their count in the summary.
      // C-1204-02: at most MAX_AUDIT_REROUTES returns per job (replaces the one round after a skipped stage);
      // the exhausted mark of the current stage is lifted so the orchestrator gets a new chance in that round.
      // Older jobs: a skipped stage already used its one round.
      const reroutesDone = state.enrichment_offsets[ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY] === 1
        ? MAX_AUDIT_REROUTES : Number(state.enrichment_offsets[AUDIT_REROUTE_COUNT_KEY] ?? 0);
      const legacySkipped = state.enrichment_offsets[ORCHESTRATOR_SKIPPED_KEY] === 1 && reroutesDone >= MAX_AUDIT_REROUTES;
      if (unpromotedRemaining > 0 && reroutesDone < MAX_AUDIT_REROUTES && !legacySkipped) {
        state.enrichment_offsets[AUDIT_REROUTE_COUNT_KEY] = reroutesDone + 1;
        delete state.enrichment_offsets[state.enrichment_offsets[STAGE2_KEY] === 1
          ? ORCHESTRATOR_EXHAUSTED_STAGE2_KEY : ORCHESTRATOR_EXHAUSTED_STAGE1_KEY];
        delete state.enrichment_offsets[ORCHESTRATOR_SKIPPED_KEY];
        // recalculate_job_progress can mark the job done while source-check
        // items are still waiting for promotion. Keep it discoverable by cron.
        const resumed = await updateJobStatus(jobId, 'processing');
        if (!resumed) {
          return {
            job_id: jobId,
            stage: state.stage,
            step: 'job-completion-auditor',
            classification: 'retryable_error',
            reason: 'could not resume job with unpromoted items',
          };
        }
        // C-1201-16: the chains, their pages, the admission and the audit start again, as for stage 2 - the items
        // promoted in this round go through the whole enrichment (was: only the audit offset was reset, the chain
        // pointer stayed at the end and the stage jumped from the orchestrator straight back to the audit). Items
        // already done are skipped by the per-item ledger.
        resetChainsForStage2(state);
        await saveState(state);

        return {
          job_id: jobId,
          stage: state.stage,
          step: 'job-completion-auditor',
          classification: 'success',
          unpromoted_items_remaining: unpromotedRemaining,
          note: 'audit found unpromoted items invisible to its own query — routing back to orchestrator stage to finish verification/promotion',
        };
      }

      // C-1207-16: items without a final outcome of their AI chain go back through the chains once (journal, job_id,
      // attempts, refusal memory) - the audit no longer heals them directly; after that they are listed as problems
      const aiChainRequired = Number(state.enrichment_offsets[AI_CHAIN_REQUIRED_KEY] ?? 0);
      delete state.enrichment_offsets[AI_CHAIN_REQUIRED_KEY];
      if (aiChainRequired > 0 && Number(state.enrichment_offsets[AI_CHAIN_REROUTE_KEY] ?? 0) < 1) {
        state.enrichment_offsets[AI_CHAIN_REROUTE_KEY] = 1;
        rerouteAiChains(state);
        await saveState(state);
        return { job_id: jobId, stage: state.stage, step: 'job-completion-auditor', classification: 'success',
          ai_chain_required_items: aiChainRequired, note: 'items without a final AI chain outcome: back to the AI chains' };
      }

      const admissionBlocked = Number(result.data?.admission_blocked_items ?? 0);
      // D10 25.10.2026 (point 4): only real blockers stop the job; words with a
      // review reason are listed when the job completes.
      const gateSplit = admissionBlocked > 0
        ? await gateReviewSplit(jobId, admissionBlocked)
        : { blocking: 0, review: [] as ReviewEntry[] };
      if (admissionBlocked > 0 && gateSplit.blocking > 0) {
        // D10_job_continuity_v2: the job ran to the end; blocked items are problems
        const stage2 = await startStage2IfDue(jobId, state, 'admission_blocked');
        if (stage2) return stage2;
        return await finishJobWithProblems(jobId, state, {
          admission_blocked_items: admissionBlocked,
          admission_blocking_items: gateSplit.blocking,
          ...(gateSplit.readError ? { review_split_read_error: gateSplit.readError } : {}),
        });
      }

      const stillIncomplete = Number(result.data?.items_still_incomplete_after_heal ?? 0);

      if (stillIncomplete > 0) {
        const auditHealPass = Number(state.enrichment_offsets["__d10_audit_heal_pass"] ?? 0);
        if (auditHealPass >= 1) {
          // D10_job_continuity_v2: incomplete items are problems, the job is completed
          const stage2 = await startStage2IfDue(jobId, state, 'incomplete_after_heal');
          if (stage2) return stage2;
          return await finishJobWithProblems(jobId, state, {
            items_still_incomplete_after_heal: stillIncomplete,
          });
        }

        state.enrichment_offsets["__d10_audit_heal_pass"] = auditHealPass + 1;
        state.audit_offset = 0;
        state.last_error = '__second_pass_incomplete__';
      } else {
        // Everything available has been processed. Any failed item, skipped
        // page or skipped step ends the job as needs_manual_review with the
        // complete list (enrichment, promotion, skipped pages and steps).
        // C-1114-03: stage 1 ends here; the failure report and the completion enforcement run at the end of stage 2
        const stage2 = await startStage2IfDue(jobId, state, 'audit_passed');
        if (stage2) return stage2;
        const report = await jobFailureReport(jobId, state.enrichment_offsets);
        if (report.hasFailures) {
          // D10_job_continuity_v2: failed items / skipped parts are listed, the job is completed
          // C-1201-15: with the count of items that never got promoted
          return await finishJobWithProblems(jobId, state,
            unpromotedRemaining > 0 ? { unpromoted_items_remaining: unpromotedRemaining } : {});
        }
        const enforcementRollout = resolveCompletionEnforcementRollout(
          jobId,
          COMPLETION_ENFORCEMENT_MODE,
          COMPLETION_ENFORCEMENT_CANARY_JOB_IDS,
        );

        if (enforcementRollout.enforce) {
          return await finalizeWithCompletionEnforcement(
            jobId,
            state,
            enforcementRollout,
            result,
          );
        }

        // D10 25.10.2026 (point 4): words "for review" are listed with the
        // completed job (admission gate + translation marks).
        const reviewItems = [
          ...(admissionBlocked > 0 ? gateSplit.review : (await gateReviewSplit(jobId, 0)).review),
          ...(await markedReviewEntries(jobId)),
        ];
        const finalized = await updateJobStatus(jobId, 'completed', {
          supervisor_completed_at: new Date().toISOString(),
          execution_completed: true,
          review_items: reviewItems,
          review_count: reviewItems.length,
        });
        if (!finalized) throw new Error('Failed to persist final job status');
        state.stage = 'done';
        state.last_error = null;
        await refreshJobProblemCards(jobId);

        // Package 3B shadow observation is deliberately post-terminal:
        // get_completion_evidence_snapshot_v1 rejects non-terminal jobs.
        // Persist the legacy terminal decision first, then ask the auditor
        // to record completion-contract/v1 diagnostics. A shadow failure is
        // observable but never changes the legacy status or stage.
        await saveState(state);

        const contractShadowResult = await callWorker(
          'job-completion-auditor',
          {
            job_id: jobId,
            mode: 'contract_shadow',
          },
        );

        if (!contractShadowResult.ok) {
          console.error(
            'pipeline-supervisor: completion contract shadow failed',
            jobId,
            safeStringify(
              contractShadowResult.network_error ?? contractShadowResult.data,
            ),
          );
        }

        return {
          job_id: jobId,
          stage: state.stage,
          step: 'job-completion-auditor',
          classification: 'success',
          items_checked: result.data?.items_checked,
          items_still_incomplete_after_heal:
            result.data?.items_still_incomplete_after_heal,
          has_more: false,
          contract_shadow: {
            attempted: true,
            recorded: contractShadowResult.ok,
            detail: contractShadowResult.data,
          },
        };
      }
    }

    await saveState(state);

    return {
      job_id: jobId,
      stage: state.stage,
      step: 'job-completion-auditor',
      classification: 'success',
      items_checked: result.data?.items_checked,
      items_still_incomplete_after_heal: result.data?.items_still_incomplete_after_heal,
      has_more: hasMore,
    };
  }

  return {
    job_id: jobId,
    stage: state.stage,
    action: 'no-op',
  };
}

async function processOneStepWithLock(jobId: string): Promise<Record<string, unknown>> {
  const token = await claimJob(jobId);

  if (!token) {
    return {
      job_id: jobId,
      action: 'skipped',
      reason: 'locked by another in-flight tick',
    };
  }

  const run = newRun(jobId, token);
  return await withRun(run, async () => {
    try {
      run.longStep = await nextStepIsLong(jobId);
      return await processOneStep(jobId);
    } finally {
      await releaseJob(run);
    }
  });
}

type StepLogRow = {
  job_id: string; tick_id: string; step_no: number; started_at: string; duration_ms: number;
  stage: string | null; step: string | null; classification: string | null;
  processed: number | null; result: Record<string, unknown>;
};

// one row per step, written once per job per tick (never breaks the tick)
async function writeStepLog(rows: StepLogRow[]): Promise<void> {
  if (!rows.length) return;
  const { error } = await supabase.rpc('d10_log_pipeline_steps_v1', { p_rows: rows });
  if (error) console.warn('pipeline-supervisor: step log failed', safeStringify(error));
}

function compactResult(result: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(result ?? {})) {
    if (['enrichment_failed_items', 'promotion_failed_items', 'assessments', 'report',
      'review_items', 'results'].includes(key)) continue;
    const text = typeof value === 'string' ? value : JSON.stringify(value ?? null);
    // C-1201-15: the step's detail (the error text of a failed / skipped step) stays in the step log, cut to 1500
    if (key === 'detail') { out[key] = text && text.length > 1500 ? `${text.slice(0, 1500)}…` : value; continue; }
    out[key] = text && text.length > 300 ? `${text.slice(0, 300)}…` : value;
  }
  return out;
}

// C-1123-25: when the nearest unfinished source check of the job may run again: now for a pending check, else the
// earliest next_retry_at of retry_scheduled checks; null = none (or the read failed -> no in-tick wait).
// Item ids first, then the checks (no embedded join over the whole history, C-1122-15).
async function nearestSourceRetryMs(jobId: string): Promise<number | null> {
  // C-1206-06: all items by key, their unfinished checks in chunks (was 1000 IDs in one URL: the request failed on a
  // big job and the in-tick wait was silently lost)
  let checks: any[];
  try {
    const items = await readAllByKey((after, size) => {
      let q = supabase.from('lexeme_processing_items').select('id').eq('job_id', jobId).order('id').limit(size);
      if (after) q = q.gt('id', after);
      return q;
    }, (r: any) => r.id);
    if (!items.length) return null;
    checks = await readAllIn(items.map((r: any) => r.id), (chunk, after, size) => {
      let q = supabase.from('lexeme_source_checks').select('id, status, next_retry_at')
        .in('item_id', chunk).in('status', ['pending', 'retry_scheduled']).order('id').limit(size);
      if (after) q = q.gt('id', after);
      return q;
    }, (r: any) => r.id);
  } catch { return null; }
  if (!checks.length) return null;
  let nearest: number | null = null;
  for (const c of checks as any[]) {
    const at = c.status === 'pending' || !c.next_retry_at ? Date.now() : Date.parse(String(c.next_retry_at));
    if (Number.isFinite(at) && (nearest === null || at < nearest)) nearest = at;
  }
  return nearest;
}

// All steps of one job within one tick (under one lock, renewed per step).
export async function processJobForTick(jobId: string, tickId: string, tickStart: number):
  Promise<Record<string, unknown>> {
  const token = await claimJob(jobId);
  if (!token) {
    return { job_id: jobId, action: 'skipped', reason: 'locked by another in-flight tick' };
  }
  return await withRun(newRun(jobId, token), () => processClaimedJobForTick(jobId, tickId, tickStart));
}
async function processClaimedJobForTick(jobId: string, tickId: string, tickStart: number):
  Promise<Record<string, unknown>> {
  const run = currentRun(jobId)!;
  const steps: Record<string, unknown>[] = [];
  const log: StepLogRow[] = [];
  // D10 13.11.2026 (agreed): an orchestrator answer "incomplete" with the same
  // number of remaining source checks as the previous step of this tick means
  // nothing moves (a check waits for its retry) - stop the tick instead of
  // calling the orchestrator twice a second (job c0452b5a: ~60 calls in 1 min).
  let lastRemaining: number | null = null;
  let stalled = false;
  let lockLost = false;
  // C-1207-18: an open continuation waits for a long step that did not fit into this tick -> the next tick starts at once
  let longStepWaits = false;
  // C-1123-25: when the lock was last renewed (claimJob at the start of the tick), for the in-tick wait
  let lastLockRenewMs = Date.now();
  let inTickWaits = 0;
  let pendingWaitMs = 0;
  try {
    for (let stepNo = 1; stepNo <= MAX_STEPS_PER_TICK; stepNo++) {
      if (stepNo > 1) {
        if (Date.now() - tickStart > STEP_START_BUDGET_MS) break;
        // renew the lock: the next tick must not take the job while a step runs; not renewed = not ours any more
        if (!(await renewJobLock(run))) { lockLost = true; break; }
        lastLockRenewMs = Date.now();
      }
      // C-1207-18: the continuation of a risky review is its own long step; it starts only with enough tick time left
      run.longStep = false;
      if (await nextStepIsLong(jobId)) {
        if (!longStepAllowed({ nowMs: Date.now(), tickStartMs: tickStart })) { longStepWaits = true; break; }
        run.longStep = true;
      }
      const startedAt = Date.now();
      run.workerCalls = [];
      let result: Record<string, unknown>;
      try {
        result = await processOneStep(jobId);
      } catch (stepError) {
        result = { job_id: jobId, error: safeStringify(stepError) };
      }
      // C-1123-16: worker calls of this step, start relative to the step start (diagnostics only)
      const workerCalls = (run.workerCalls ?? []).map(c => ({ ...c, started_at: Number(c.started_at) - startedAt }));
      run.workerCalls = null;
      steps.push(result);
      log.push({
        job_id: jobId, tick_id: tickId, step_no: stepNo,
        started_at: new Date(startedAt).toISOString(), duration_ms: Date.now() - startedAt,
        stage: typeof result.stage === 'string' ? result.stage : null,
        step: typeof result.step === 'string' ? result.step : (typeof result.action === 'string' ? result.action : null),
        classification: typeof result.classification === 'string' ? result.classification : null,
        processed: Number.isFinite(Number(result.processed)) ? Number(result.processed)
          : Number.isFinite(Number(result.items_checked)) ? Number(result.items_checked) : null,
        result: { ...compactResult(result), ...(workerCalls.length ? { worker_calls: workerCalls } : {}),
          ...(pendingWaitMs > 0 ? { waited_in_tick_ms: pendingWaitMs } : {}) },
      });
      pendingWaitMs = 0;
      if (!continueAfterStep(result)) {
        // C-1123-25: a quota wait whose moment is close -> wait inside this tick, then the next step
        if (result.retry_after_cooldown === true && typeof result.retry_at === 'string' &&
            await sleepInsideTick(Date.parse(result.retry_at))) continue;
        break;
      }
      if (result.orchestrator_incomplete === true) {
        const remaining = Number(result.source_checks_remaining);
        if (Number.isFinite(remaining)) {
          if (lastRemaining !== null && remaining >= lastRemaining) {
            // C-1123-25: nothing moved because the remaining checks wait for their retry; if the nearest one is
            // due soon, wait for it inside this tick (was: stop the tick, next cron tick up to a minute later)
            if (await sleepInsideTick(await nearestSourceRetryMs(jobId))) { lastRemaining = null; continue; }
            stalled = true; break;
          }
          lastRemaining = remaining;
        }
      } else {
        lastRemaining = null;
      }
      if (run.lockLost) { lockLost = true; break; }   // C-1207-18: a state save was refused - the job is not ours
    }
  } finally {
    await releaseJob(run);
    await writeStepLog(log);
  }
  // C-1123-25: wait inside the tick when the moment is close enough (see waitInsideTickMs); the wait is recorded
  // in the step log of the next step (result.waited_in_tick_ms)
  async function sleepInsideTick(dueAtMs: number | null): Promise<boolean> {
    if (inTickWaits >= 6) return false;
    const wait = waitInsideTickMs({ nowMs: Date.now(), tickStartMs: tickStart, stepStartBudgetMs: STEP_START_BUDGET_MS,
      lastLockRenewMs, lockStaleMs: LOCK_STALE_SECONDS * 1000, dueAtMs });
    if (wait <= 0) return false;
    inTickWaits++;
    await new Promise((resolve) => setTimeout(resolve, wait));
    pendingWaitMs += wait;
    return true;
  }
  // the last step as before (same shape for anyone reading the tick response),
  // plus how many steps this tick made
  // D10 12.11.2026 (tempo): the last step allowed another one, so the tick
  // stopped only on its time / step budget - this job has work right now.
  const lastStep = steps[steps.length - 1];
  const moreWork = !lockLost && (longStepWaits || (!stalled && Boolean(lastStep) && continueAfterStep(lastStep)));
  return { ...(lastStep ?? { job_id: jobId }), steps_this_tick: steps.length, more_work: moreWork,
    long_step_waits: longStepWaits || undefined,
    orchestrator_stalled: stalled || undefined,
    steps: steps.length > 1 ? steps.map(compactResult) : undefined };
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  try {
    const body = await req.json().catch(() => ({}));
    const explicitJobId =
      typeof body.job_id === 'string' && body.job_id.trim()
        ? body.job_id.trim()
        : null;

    let jobIds: string[];
    let debugInfo: Record<string, unknown> = {};

    if (explicitJobId) {
      jobIds = [explicitJobId];
    } else {
      const candidateLimit = Math.max(MAX_JOBS_PER_TICK * 20, 200);

      const { data: candidateJobs, error: candidateError } = await supabase
        .rpc('get_active_pipeline_jobs', { p_limit: candidateLimit });

      if (candidateError) {
        return jsonResponse({
          ok: false,
          stage: 'discover_jobs',
          error: safeStringify(candidateError),
        }, 500);
      }

      const candidateIds = (candidateJobs ?? []).map((j: any) => j.id as string);

      // C-1204-02: queue - the oldest active job(s) only; the rest wait in creation order
      jobIds = candidateIds.slice(0, Math.min(MAX_ACTIVE_ANALYSIS_JOBS, MAX_JOBS_PER_TICK));

      debugInfo = {
        candidates_found: candidateIds.length,
        selected_for_this_tick: jobIds.length,
        queued: Math.max(0, candidateIds.length - jobIds.length),
      };
    }

    // D10 27.10.2026 (agreed, speed): the jobs of a tick in parallel, each
    // with several steps (processJobForTick). An explicit job_id (manual call)
    // keeps the old single step.
    const tickStart = Date.now();
    const tickId = crypto.randomUUID();
    const results: Record<string, unknown>[] = await Promise.all(jobIds.map(async (jobId) => {
      try {
        return explicitJobId
          ? await processOneStepWithLock(jobId)
          : await processJobForTick(jobId, tickId, tickStart);
      } catch (err) {
        return { job_id: jobId, error: safeStringify(err) };
      }
    }));

    // D10 12.11.2026 (tempo): start the next tick now if a job still has work
    // (its locks are already released above). Waits (residue, rate limit) are
    // not "more work": they keep the one-minute cron rhythm.
    const kickDepthIn = Number.isSafeInteger(body.kick_depth) && body.kick_depth > 0 ? body.kick_depth : 0;
    let kick: Record<string, unknown> | null = null;
    if (!explicitJobId && results.some((r) => r?.more_work === true)) {
      if (kickDepthIn < MAX_KICK_DEPTH) {
        const { error: kickError } = await supabase.rpc('d10_kick_pipeline_supervisor_v1',
          { p_depth: kickDepthIn + 1 });
        kick = kickError ? { requested: false, error: safeStringify(kickError) }
          : { requested: true, depth: kickDepthIn + 1 };
        if (kickError) console.warn('pipeline-supervisor: kick failed', safeStringify(kickError));
      } else {
        kick = { requested: false, reason: 'max kick depth, cron continues', depth: kickDepthIn };
      }
    }

    return jsonResponse({
      ok: true,
      jobs_processed: jobIds.length,
      debug: debugInfo,
      kick,
      results,
    });
  } catch (err) {
    return jsonResponse(
      {
        ok: false,
        stage: 'unhandled_exception',
        error: safeStringify(err),
        stack: err instanceof Error ? err.stack : null,
      },
      500,
    );
  }
});
