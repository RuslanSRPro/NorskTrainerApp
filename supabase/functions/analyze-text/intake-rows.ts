// C-1206-04 (decided 06.12.2026, D74): the composition of the job (its items and their source checks) is written in
// ONE call (public.d10_create_analysis_job_v1, one transaction): either the whole job or nothing - never a job with
// part of its items and no source checks that the orchestrator never starts. This module turns the planned items into
// the rows of that call, with the same fields insertItems() wrote one by one before (no behaviour change per item).

export type IntakeRow = {
  expression_id: string | null;
  lexeme_id: string | null;
  raw_input: string | null;
  normalized_input: string | null;
  normalized_lemma: string | null;
  surface_form: string | null;
  pos: string | null;
  match_type: string;
  status: string;
  current_stage: string;
  result_summary: Record<string, unknown>;
  // source checks (5 per item) are created for this row
  source_checks: boolean;
  check_query: string | null;
  check_lexeme_id: string | null;
  // an already verified unit goes to the semantic enrichment queue (skip path)
  enqueue_kind: 'lexeme' | 'expression' | null;
  enqueue_id: string | null;
};

export type IntakeCounters = {
  expressionItems: number;
  tokenItems: number;
  lexeme360NetworkItems: number;
  generatedExpressionCandidates: number;
  skippedAlreadyVerified: number;
  homonymRechecksForced: number;
  surfaceProbeItems: number;
};

export function buildIntakeRows(items: any[], ingestionVersion: string, probeStrategy: string, probeStage: string):
  { rows: IntakeRow[]; counters: IntakeCounters } {
  const counters: IntakeCounters = { expressionItems: 0, tokenItems: 0, lexeme360NetworkItems: 0,
    generatedExpressionCandidates: 0, skippedAlreadyVerified: 0, homonymRechecksForced: 0, surfaceProbeItems: 0 };
  const rows: IntakeRow[] = [];
  for (const item of items) {
    // D10 27.10.2026: a surface probe waits at its own stage without source checks
    if (item.match_strategy === probeStrategy) {
      rows.push({ expression_id: null, lexeme_id: null, raw_input: item.raw_input ?? null,
        normalized_input: item.normalized_input ?? null, normalized_lemma: item.normalized_lemma ?? null,
        surface_form: item.surface_form ?? null, pos: null, match_type: 'token', status: 'pending',
        current_stage: probeStage,
        result_summary: { ingestion_version: ingestionVersion, token_start: item.token_start, token_end: item.token_end,
          usage_context: item.usage_context ?? null, match_strategy: probeStrategy, probe_version: 'd10_surface_probe_v1' },
        source_checks: false, check_query: null, check_lexeme_id: null, enqueue_kind: null, enqueue_id: null });
      counters.tokenItems++; counters.surfaceProbeItems++;
      continue;
    }
    const skip = Boolean(item.skip_source_checks);
    const isExpressionPath = item.match_type === 'expression';
    const resolved = item.resolved ?? null;
    rows.push({
      expression_id: item.expression_id ?? null,
      lexeme_id: skip && !isExpressionPath ? (resolved?.lexeme_id ?? null) : null,
      raw_input: item.raw_input ?? null,
      normalized_input: item.normalized_input ?? null,
      normalized_lemma: item.normalized_lemma ?? null,
      surface_form: item.surface_form ?? null,
      pos: item.pos ?? null,
      match_type: item.match_type,
      status: skip ? 'done' : 'pending',
      current_stage: skip ? 'semantic_audit' : 'source_checks',
      result_summary: {
        ingestion_version: ingestionVersion,
        token_start: item.token_start,
        token_end: item.token_end,
        usage_context: item.usage_context ?? null,
        expression_subtype: item.expression_subtype ?? null,
        verification_status: item.verification_status ?? null,
        match_strategy: item.match_strategy ?? null,
        compound_normalized: item.compound_normalized ?? null,
        network_root_lemma: item.network_root_lemma ?? null,
        resolved_lexeme_id: resolved?.lexeme_id ?? null,
        resolved_lemma: resolved?.lemma ?? null,
        resolved_pos: resolved?.pos ?? null,
        resolved_form_type: resolved?.form_type ?? null,
        resolved_confidence: resolved?.confidence ?? null,
        resolved_source: resolved?.source ?? null,
        resolved_features: resolved?.grammatical_features ?? null,
        ...(skip ? { promotion_status: 'already_verified_skip', promotion_version: 'ingestion_skip_already_verified_v1' } : {}),
        ...(item._homonym_recheck_forced ? { homonym_recheck_forced: true, homonym_recheck_version: 'homonym_recheck_v1' } : {}),
      },
      source_checks: !skip,
      check_query: skip ? null : (isExpressionPath ? item.normalized_lemma : (item.normalized_lemma || item.normalized_input)) ?? null,
      check_lexeme_id: skip ? null : (resolved?.lexeme_id ?? null),
      enqueue_kind: skip ? (isExpressionPath && item.expression_id ? 'expression'
        : !isExpressionPath && resolved?.lexeme_id ? 'lexeme' : null) : null,
      enqueue_id: skip ? (isExpressionPath ? (item.expression_id ?? null) : (resolved?.lexeme_id ?? null)) : null,
    });
    if (isExpressionPath) counters.expressionItems++; else counters.tokenItems++;
    if (item.match_strategy === 'lexeme360_network_candidate') counters.lexeme360NetworkItems++;
    if (item.match_strategy === 'candidate_generator') counters.generatedExpressionCandidates++;
    if (item._homonym_recheck_forced) counters.homonymRechecksForced++;
    if (skip) counters.skippedAlreadyVerified++;
  }
  return { rows, counters };
}

// C-1206-04: the request key of the app (same key = the same job, never a second one). Only a short safe token.
export function requestKeyOf(value: unknown): string | null {
  const key = typeof value === 'string' ? value.trim() : '';
  return /^[A-Za-z0-9_-]{8,100}$/.test(key) ? key : null;
}
