-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION private.synonym_repair_stale_child_v1(p_limit integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE n integer := 0; r record;
BEGIN
  FOR r IN SELECT c.id, c.source_job_id FROM public.synonym_candidate_queue c JOIN public.lexeme_processing_jobs j ON j.id = c.child_job_id
           WHERE c.dispatch_status = 'in_child_job' AND j.finished_at IS NOT NULL AND j.finished_at < now() - interval '10 minutes'
           ORDER BY c.id LIMIT greatest(coalesce(p_limit, 50), 1) FOR UPDATE OF c SKIP LOCKED LOOP
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'enrichment_done', enrichment_done_at = now(),
      target_entity_ids = public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)), c.target_kind),
      verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb) || jsonb_build_object('stale_child_repaired_at', now()),
      updated_at = now()
    WHERE c.id = r.id;
    PERFORM public.d10_synonym_enqueue_refresh_v1(r.id, r.source_job_id, 'stale_child_repaired');
    n := n + 1;
  END LOOP;
  RETURN n;
END
$function$
