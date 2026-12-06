-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_close_child_job_v1(p_job_id uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  UPDATE public.lexeme_processing_jobs j SET
    total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
    input_text = coalesce((SELECT string_agg(DISTINCT lower(btrim(c.target_text)), E'\\n')
                  FROM public.synonym_candidate_queue c WHERE c.child_job_id = p_job_id), ''),
    summary = j.summary || jsonb_build_object('total_items',
      (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id)),
    updated_at = now()
  WHERE j.id = p_job_id;
$function$
