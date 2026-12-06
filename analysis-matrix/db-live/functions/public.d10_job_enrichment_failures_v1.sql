-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_job_enrichment_failures_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'chain',s.chain,'item_id',s.item_id,'lexeme_id',s.lexeme_id,
    'expression_id',s.expression_id,'attempt_count',s.attempt_count,
    'outcome_code',s.outcome_code,'error',s.last_error)
    ORDER BY s.chain,s.item_id),'[]'::jsonb)
  FROM private.d10_job_enrichment_item_state_v1 s
  WHERE s.job_id=p_job_id AND s.status='failed';
$function$
