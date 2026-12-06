-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_release boolean
CREATE OR REPLACE FUNCTION public.d10_job_stage2_pull_v1(p_job_id uuid, p_release boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-07: pipeline-supervisor calls it before stage 2 of a job ends. Answers of the resolver for the candidates
-- this job owns (verification_evidence.stage2_job) become items of the job:
--  * word with the parts of speech of its Ordbøkene articles -> one item per part of speech (no other expansion);
--  * expression found in the catalog -> one item;
--  * head word needed (no card) -> the head word is an item of this job; after its Ordbøkene chain the resolver looks
--    the expression up again (d10_expr_resolver_lease_v1) and the next call adds it.
-- added > 0 -> the supervisor runs the chains again; waiting > 0 -> the resolver still works.
-- p_release = true (end of stage 2): C-1114-09 - the owned candidates that are left are PARKED for the next analysis
-- (no child job): verification_evidence.stage2_unfinished; the job report lists them.
DECLARE v_released integer:=0;
BEGIN
  PERFORM pg_advisory_xact_lock(20261027,2);
  INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload)
  SELECT 'candidate:'||p_job_id||':'||c.id,to_jsonb(c)
  FROM public.synonym_candidate_queue c
  WHERE c.verification_evidence->>'stage2_job'=p_job_id::text
    AND c.dispatch_status='awaiting_parent'
  ON CONFLICT DO NOTHING;
  UPDATE public.synonym_candidate_queue c SET
    dispatch_status='not_dispatchable',stage1_status='needs_manual_review',
    verification_evidence=(coalesce(c.verification_evidence,'{}'::jsonb)-'stage2_job')||
      jsonb_build_object('stage2_unfinished',p_job_id,'stage2_unfinished_at',now(),
        'stage2_unfinished_reason','stage2_scope_frozen_manual_only'),updated_at=now()
  WHERE c.verification_evidence->>'stage2_job'=p_job_id::text AND c.dispatch_status='awaiting_parent';
  GET DIAGNOSTICS v_released=ROW_COUNT;
  UPDATE public.synonym_candidate_queue c SET verification_evidence=c.verification_evidence-'stage2_job',updated_at=now()
  WHERE c.verification_evidence->>'stage2_job'=p_job_id::text;
  UPDATE public.lexeme_processing_jobs SET summary=coalesce(summary,'{}'::jsonb)||
    jsonb_build_object('stage2_synonym_membership_closed',true,
      'stage2_synonym_membership_closed_at',coalesce(summary->'stage2_synonym_membership_closed_at',to_jsonb(now())),
      'stage2_synonyms_deferred_manual',coalesce((summary->>'stage2_synonyms_deferred_manual')::int,0)+v_released)
  WHERE id=p_job_id AND (v_released>0 OR summary->>'stage2_synonym_membership_closed' IS DISTINCT FROM 'true');
  -- Both legacy pull(false) and seal(true) now only park candidates. Neither can append items.
  RETURN jsonb_build_object('ok',true,'added',0,'waiting',0,'released',v_released,'membership_frozen',true);
END;
$function$
