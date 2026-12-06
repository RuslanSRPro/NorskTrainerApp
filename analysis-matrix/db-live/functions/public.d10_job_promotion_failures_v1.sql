-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_job_promotion_failures_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'item_id', i.id,
    'lemma', coalesce(i.normalized_lemma, i.surface_form),
    'pos', i.pos,
    'match_type', i.match_type,
    'error', i.last_error,
    'source_checks', i.result_summary #> '{d10_promotion_failure,source_checks}')
    ORDER BY i.id), '[]'::jsonb)
  FROM public.lexeme_processing_items i
  WHERE i.job_id = p_job_id
    AND i.result_summary ->> 'promotion_status' = 'promotion_failed';
$function$
