-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_cursor text, p_limit integer, p_expected_snapshot_token text
CREATE OR REPLACE FUNCTION public.get_completion_evidence_snapshot_v2(p_job_id uuid, p_cursor text DEFAULT NULL::text, p_limit integer DEFAULT 20, p_expected_snapshot_token text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
 SET work_mem TO '16MB'
AS $function$
DECLARE
  snapshot jsonb;
  gray_ids uuid[];
  gray_items jsonb;
  gray_count integer;
  page_entities jsonb;
  effective_state text;
  probe_ids uuid[];
  probe_items jsonb;
  probe_count integer;
BEGIN
  snapshot := public.get_completion_evidence_snapshot_v1(
    p_job_id,p_cursor,p_limit,p_expected_snapshot_token);
  -- D10 25.10.2026 (point 4): admission fields of each unresolved item
  snapshot := jsonb_set(snapshot, '{unresolved_items}', coalesce((
    SELECT jsonb_agg(u.item || coalesce((
      SELECT jsonb_strip_nulls(jsonb_build_object(
        'admission_reason', i.result_summary->>'admission_reason',
        'admission_status', i.result_summary->>'admission_status',
        'promotion_status', i.result_summary->>'promotion_status',
        'normalized_lemma', i.normalized_lemma,
        'pos', i.pos))
      FROM public.lexeme_processing_items i
      WHERE i.job_id = p_job_id AND i.id::text = u.item->>'item_id'), '{}'::jsonb) ORDER BY u.ord)
    FROM jsonb_array_elements(coalesce(snapshot->'unresolved_items', '[]'::jsonb)) WITH ORDINALITY AS u(item, ord)
  ), '[]'::jsonb));
  -- D10 27.10.2026 (agreed): a closed "surface as lemma" probe is not a word
  -- of the job (like a function word): it leaves unresolved_items and is
  -- listed in excluded_items. A probe that still waits stays unresolved.
  SELECT coalesce(array_agg(i.id ORDER BY i.id),'{}'::uuid[]),
    coalesce(jsonb_agg(jsonb_build_object('item_id',i.id,
      'raw_input',i.raw_input,'normalized_input',i.normalized_input,
      'status',i.status,'current_stage',i.current_stage,
      'promotion_status',i.result_summary->>'promotion_status',
      'admission_status',i.result_summary->>'admission_status',
      'admission_reason',i.result_summary->>'admission_reason',
      'reason','surface_probe') ORDER BY i.id),'[]'::jsonb),
    count(*)
  INTO probe_ids, probe_items, probe_count
  FROM public.lexeme_processing_items i
  WHERE i.job_id=p_job_id AND i.lexeme_id IS NULL AND i.expression_id IS NULL
    AND i.status='done' AND i.current_stage='admission_gate'
    AND i.result_summary->>'promotion_status'='not_promoted'
    AND i.result_summary->>'admission_status'='rejected'
    AND i.result_summary->>'admission_reason' LIKE 'surface\\_probe\\_%'
    AND i.result_summary->'admission_decision'->>'rule_type'='surface_probe';
  IF probe_count > 0 THEN
    snapshot := jsonb_set(snapshot,'{unresolved_items}',coalesce((
      SELECT jsonb_agg(u.item ORDER BY u.ord)
      FROM jsonb_array_elements(coalesce(snapshot->'unresolved_items','[]'::jsonb))
        WITH ORDINALITY AS u(item, ord)
      WHERE NOT ((u.item->>'item_id') = ANY(SELECT unnest(probe_ids)::text))
    ),'[]'::jsonb));
    snapshot := jsonb_set(snapshot,'{counts,unresolved_items}',
      to_jsonb(greatest(0,coalesce((snapshot->'counts'->>'unresolved_items')::integer,0)-probe_count)));
    snapshot := jsonb_set(snapshot,'{counts,excluded_items}',
      to_jsonb(coalesce((snapshot->'counts'->>'excluded_items')::integer,0)+probe_count));
    snapshot := jsonb_set(snapshot,'{excluded_items}',
      coalesce(snapshot->'excluded_items','[]'::jsonb)||probe_items);
  END IF;

  SELECT coalesce(array_agg(i.expression_id),'{}'::uuid[]),
    coalesce(jsonb_agg(jsonb_build_object('item_id',i.id,
      'expression_id',i.expression_id,'reason','unverified_family_candidate')
      ORDER BY i.id),'[]'::jsonb), count(*)
  INTO gray_ids,gray_items,gray_count
  FROM public.lexeme_processing_items i
  JOIN private.d10_job_family_injections_v1 ledger
    ON ledger.job_id=i.job_id AND ledger.item_id=i.id
      AND ledger.expression_id=i.expression_id
  WHERE i.job_id=p_job_id AND i.current_stage='admission_gate'
    AND i.result_summary->>'promotion_status'='not_promoted';

  SELECT coalesce(jsonb_agg(
    CASE WHEN entity->>'entity_kind'='lexeme' THEN
      jsonb_set(jsonb_set(entity,'{identity,naob_forms}',to_jsonb(EXISTS (
        SELECT 1 FROM public.lexeme_naob_forms_v1 nf WHERE nf.lexeme_id::text = entity->>'entity_id'))),'{relations}',coalesce((
        SELECT jsonb_agg(relation)
        FROM jsonb_array_elements(coalesce(entity->'relations','[]'::jsonb)) relation
        WHERE NOT (relation->>'expression_id'=ANY(
          SELECT unnest(gray_ids)::text))
      ),'[]'::jsonb))
    ELSE entity END ORDER BY ordinal), '[]'::jsonb)
  INTO page_entities
  FROM jsonb_array_elements(snapshot->'page'->'entities')
    WITH ORDINALITY AS page(entity,ordinal)
  WHERE NOT (entity->>'entity_kind'='expression'
    AND entity->>'entity_id'=ANY(SELECT unnest(gray_ids)::text));

  -- A gray member has completed its own checks but has insufficient
  -- evidence. It cannot turn the whole job failed or under review.
  SELECT CASE
    WHEN job.status='failed' THEN 'failed'
    WHEN job.status IN ('partial','needs_manual_review')
      OR coalesce(supervisor.stage,'')='needs_manual_review'
      THEN 'needs_manual_review'
    WHEN EXISTS (SELECT 1 FROM public.lexeme_processing_items i
      WHERE i.job_id=p_job_id AND i.status='failed'
        AND NOT EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 f
          WHERE f.job_id=i.job_id AND f.item_id=i.id
            AND f.expression_id=i.expression_id
            AND i.current_stage='admission_gate'
            AND i.result_summary->>'promotion_status'='not_promoted'))
      THEN 'failed'
    WHEN EXISTS (SELECT 1 FROM public.lexeme_processing_items i
      WHERE i.job_id=p_job_id AND i.status IS DISTINCT FROM 'done'
        AND NOT EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 f
          WHERE f.job_id=i.job_id AND f.item_id=i.id
            AND f.expression_id=i.expression_id
            AND i.current_stage='admission_gate'
            AND i.result_summary->>'promotion_status'='not_promoted'))
      THEN 'needs_manual_review'
    ELSE 'completed' END INTO effective_state
  FROM public.lexeme_processing_jobs job
  LEFT JOIN public.pipeline_supervisor_state supervisor ON supervisor.job_id=job.id
  WHERE job.id=p_job_id;

  RETURN jsonb_set(
    jsonb_set(
      jsonb_set(
        jsonb_set(
          jsonb_set(snapshot,'{page,entities}',page_entities),
          '{counts,total_entities}',
          to_jsonb(greatest(0,(snapshot->'counts'->>'total_entities')::integer
            - cardinality(gray_ids)))),
        '{counts,excluded_items}',
        to_jsonb(coalesce((snapshot->'counts'->>'excluded_items')::integer,0)
          + gray_count)),
      '{excluded_items}',coalesce(snapshot->'excluded_items','[]'::jsonb)||gray_items),
    '{execution_state}',to_jsonb(effective_state));
END;
$function$
