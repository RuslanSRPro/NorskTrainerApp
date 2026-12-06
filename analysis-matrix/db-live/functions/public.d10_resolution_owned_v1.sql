-- live definition (pg_get_functiondef), overloads: 1

-- args: p_norm text, p_kind text
CREATE OR REPLACE FUNCTION public.d10_resolution_owned_v1(p_norm text, p_kind text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1114-07: a resolver answer for this text belongs to stage 2 of a job (d10_job_stage2_pull_v1 takes it)
  SELECT EXISTS(SELECT 1 FROM public.synonym_candidate_queue c
    WHERE c.source_active AND c.origin_depth=0 AND c.target_kind=p_kind AND lower(btrim(c.target_text))=p_norm
      AND ((c.dispatch_status='awaiting_parent' AND c.verification_evidence ? 'stage2_job')
        OR c.verification_evidence ? 'stage2_unfinished'));
$function$
