-- C-1122-11: stage-2 synonyms form a closed initial set. Unresolved targets wait for a manual run.
SET lock_timeout='5s'; SET statement_timeout='20s';
CREATE TABLE IF NOT EXISTS private.d10_stage2_freeze_backup_v1(key text PRIMARY KEY,payload jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE private.d10_stage2_freeze_backup_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_stage2_freeze_backup_v1 FROM PUBLIC,anon,authenticated;

DO $guard$ DECLARE d text; oid_now oid; BEGIN
SELECT p.oid INTO STRICT oid_now FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='d10_job_stage2_pull_v1';
d:=replace(pg_get_functiondef(oid_now),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_job_stage2_pull_v1(p_job_id uuid, p_release boolean DEFAULT false)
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
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_job_stage2_pull_v1(p_job_id uuid, p_release boolean DEFAULT false)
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
DECLARE
  r record;
  v_lex uuid;
  v_add record;
  v_wpos text;
  v_added integer := 0;
  v_waiting integer := 0;
  v_released integer := 0;
  v_marker text := p_job_id::text;
BEGIN
  PERFORM pg_advisory_xact_lock(20261027, 2);   -- the dispatcher's lock

  IF p_release THEN
    -- C-1114-09: no child job - the rest waits for the next analysis of its source (listed in the job report)
    UPDATE public.synonym_candidate_queue c SET
      verification_evidence = (c.verification_evidence - 'stage2_job')
        || jsonb_build_object('stage2_unfinished', p_job_id, 'stage2_unfinished_at', now(),
             'stage2_unfinished_reason', 'resolver_no_answer'),
      updated_at = now()
    WHERE c.verification_evidence->>'stage2_job' = v_marker AND c.dispatch_status = 'awaiting_parent';
    GET DIAGNOSTICS v_released = ROW_COUNT;
    -- in_job candidates keep their record; only the mark of the running stage goes
    UPDATE public.synonym_candidate_queue c SET verification_evidence = c.verification_evidence - 'stage2_job',
      updated_at = now()
    WHERE c.verification_evidence->>'stage2_job' = v_marker;
    RETURN jsonb_build_object('ok', true, 'released', v_released);
  END IF;

  FOR r IN
    SELECT DISTINCT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
           x.status, x.expression_id, x.word_pos, x.parent_lemma, x.parent_pos, x.parent_job_id,
           x.evidence->>'stage2_head_item' AS head_item
    FROM public.synonym_candidate_queue c
    LEFT JOIN public.synonym_expression_resolution_v1 x ON x.norm_text = lower(btrim(c.target_text))
    WHERE c.verification_evidence->>'stage2_job' = v_marker AND c.dispatch_status = 'awaiting_parent'
      AND c.source_active AND c.origin_depth = 0
    ORDER BY 1, 2
  LOOP
    IF r.kind = 'expression' AND r.status = 'resolved' AND r.expression_id IS NOT NULL THEN
      SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.norm, 'expression', r.expression_id,
        NULL, 'expression', 'synonym');
      IF v_add.o_added THEN v_added := v_added + 1; END IF;
    ELSIF r.kind = 'lexeme' AND r.status = 'word_ready' AND coalesce(cardinality(r.word_pos), 0) > 0 THEN
      FOREACH v_wpos IN ARRAY r.word_pos LOOP
        v_lex := NULL;
        SELECT l.id INTO v_lex FROM public.lexemes l
        WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = '' AND l.pos = v_wpos
          AND coalesce(l.dictionary_status, 'active') <> 'excluded'
        ORDER BY l.id LIMIT 1;
        SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.norm, 'lexeme', NULL,
          v_lex, v_wpos, 'synonym');
        IF v_add.o_added THEN v_added := v_added + 1; END IF;
      END LOOP;
      -- the resolution row is finished unless a candidate of another job still waits for it (the normal path)
      UPDATE public.synonym_expression_resolution_v1 x SET status = 'resolved', parent_job_id = p_job_id, updated_at = now()
      WHERE x.norm_text = r.norm AND x.status = 'word_ready'
        AND NOT EXISTS (SELECT 1 FROM public.synonym_candidate_queue o
          WHERE o.dispatch_status = 'awaiting_parent' AND o.origin_depth = 0 AND o.target_kind = 'lexeme'
            AND lower(btrim(o.target_text)) = r.norm
            AND o.verification_evidence->>'stage2_job' IS DISTINCT FROM v_marker);
    ELSIF r.kind = 'expression' AND r.status = 'parent_needed' AND coalesce(r.parent_lemma, '') <> '' THEN
      v_lex := NULL;
      SELECT l.id INTO v_lex FROM public.lexemes l
      WHERE lower(btrim(l.lemma)) = r.parent_lemma AND coalesce(l.homograph_key, '') = ''
        AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
        AND (r.parent_pos IS NULL OR l.pos = r.parent_pos)
        AND coalesce(l.dictionary_status, 'active') <> 'excluded'
      ORDER BY l.id LIMIT 1;
      SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.parent_lemma, 'lexeme', NULL,
        v_lex, r.parent_pos, 'head_word');
      IF v_add.o_added THEN v_added := v_added + 1; END IF;
      UPDATE public.synonym_expression_resolution_v1 x SET status = 'parent_waiting', parent_job_id = p_job_id,
        evidence = coalesce(x.evidence, '{}'::jsonb) || jsonb_build_object('stage2_head_item', v_add.o_item_id),
        updated_at = now()
      WHERE x.norm_text = r.norm AND x.status = 'parent_needed';
      v_waiting := v_waiting + 1;
      CONTINUE;
    ELSIF r.status = 'parent_waiting' AND r.parent_job_id = p_job_id AND r.head_item IS NOT NULL
          AND EXISTS (SELECT 1 FROM public.lexeme_processing_items hi
            WHERE hi.id::text = r.head_item AND hi.status IN ('done', 'failed', 'skipped')
              AND coalesce(hi.result_summary->>'promotion_status', '') <> 'promoted')
          AND NOT EXISTS (SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
            WHERE e.job_id = p_job_id AND e.item_id::text = r.head_item AND e.chain = 'ordbokene'
              AND e.status IN ('done', 'no_data')) THEN
      -- C-1114-08 / C-1114-09: the head word did not pass the admission in this job, its Ordbøkene chain never runs:
      -- the expression does not hold the job; it is parked for the next analysis (no child job), listed in the report
      UPDATE public.synonym_candidate_queue c SET
        verification_evidence = (c.verification_evidence - 'stage2_job')
          || jsonb_build_object('stage2_unfinished', p_job_id, 'stage2_unfinished_at', now(),
               'stage2_unfinished_reason', 'head_word_not_admitted'),
        updated_at = now()
      WHERE c.verification_evidence->>'stage2_job' = v_marker AND c.dispatch_status = 'awaiting_parent'
        AND c.target_kind = 'expression' AND lower(btrim(c.target_text)) = r.norm;
      UPDATE public.synonym_expression_resolution_v1 x SET parent_job_id = NULL, updated_at = now()
      WHERE x.norm_text = r.norm AND x.status = 'parent_waiting' AND x.parent_job_id = p_job_id;
      CONTINUE;
    ELSE
      -- not answered yet (queued / processing / retry / waiting for the head word)
      IF r.status IS NULL OR r.status IN ('queued', 'processing', 'retry_wait', 'parent_waiting', 'parent_needed',
                                           'word_ready') THEN
        v_waiting := v_waiting + 1;
      END IF;
      CONTINUE;
    END IF;

    -- processed in THIS job (as the targets added at the start of stage 2)
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job', child_job_id = p_job_id,
      dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      verification_evidence = c.verification_evidence || jsonb_build_object('in_job_stage2', p_job_id,
        'in_job_stage2_from', 'resolver')
    WHERE c.verification_evidence->>'stage2_job' = v_marker AND c.dispatch_status = 'awaiting_parent'
      AND c.target_kind = r.kind AND lower(btrim(c.target_text)) = r.norm;
  END LOOP;

  IF v_added > 0 THEN
    UPDATE public.lexeme_processing_jobs j SET
      total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
      updated_at = now()
    WHERE j.id = p_job_id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'added', v_added, 'waiting', v_waiting);
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112211_FUNCTION_CHANGED: d10_job_stage2_pull_v1'; END IF;
INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('function:d10_job_stage2_pull_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_job_stage2_pull_v1(p_job_id uuid, p_release boolean DEFAULT false)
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
$new$; END $guard$;

DO $guard$ DECLARE d text; oid_now oid; BEGIN
SELECT p.oid INTO STRICT oid_now FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='d10_job_stage2_synonyms_v1';
d:=replace(pg_get_functiondef(oid_now),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_job_stage2_synonyms_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-05 (decided 14.11.2026): called once by pipeline-supervisor when stage 1 of a job is completed
-- (summary.job_stage = 2 already written). Collects the synonyms of the stage-1 items (NAOB for expressions,
-- Bokmålsordboka for every part of speech of the words, POS clones included) and adds their targets as items of
-- THE SAME job; they go through the full chain in stage 2 and create nothing themselves (d10_item_stage2_v1).
--  * word with cards: the main card of the source's part of speech (expected_pos, Bokmål); a NAOB candidate has
--    no part of speech -> every main card of the word (as the child job did); no card of that part of speech ->
--    every main card;
--  * expression in the catalog: one item;
--  * already an item of this job (a stage-1 word): no new item, the candidate counts as processed here;
--  * C-1114-07: Bokmål word without a card -> item of this job with the part of speech of its source (expected_pos);
--    NAOB word without a card / expression not in the catalog -> the resolver, the candidate is OWNED by this job
--    (verification_evidence.stage2_job) and d10_job_stage2_pull_v1 takes the answer into this job.
-- Idempotent (summary.stage2_synonyms_at). Synonym pipeline off -> only collected, nothing added.
DECLARE
  v_job public.lexeme_processing_jobs%rowtype;
  v_cfg public.synonym_pipeline_config%rowtype;
  v_collected integer := 0;
  v_bm jsonb := '{}'::jsonb;
  r record;
  v_card record;
  v_item uuid;
  v_known integer;
  v_resolution text;
  v_items integer := 0;
  v_targets integer := 0;
  v_existing integer := 0;
  v_resolver integer := 0;
  v_cands integer := 0;
  v_n integer;
  v_statuses constant text[] := ARRAY['pending', 'enrichment_done', 'skipped_ready', 'in_child_job'];
  v_result jsonb;
  v_wpos text;
  v_add record;
BEGIN
  SELECT * INTO v_job FROM public.lexeme_processing_jobs WHERE id = p_job_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;
  IF coalesce(v_job.input_type, '') = 'synonym_candidate' THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'synonym_child_job');
  END IF;
  IF coalesce(v_job.summary, '{}'::jsonb) ? 'stage2_synonyms_at' THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'already_done', 'stage2_synonyms', v_job.summary->'stage2_synonyms');
  END IF;
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  -- the same lock as d10_synonym_dispatch_v1: the global dispatcher cannot take the fresh 'pending' candidates
  -- of this job between their collection and their injection here
  PERFORM pg_advisory_xact_lock(20261027, 2);

  v_collected := public.d10_synonym_collect_job_v1(p_job_id);
  BEGIN
    v_bm := public.d10_synonym_bm_collect_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_bm := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;

  IF v_cfg.pipeline_enabled THEN
    -- C-1122-11: parked synonyms require an explicit manual run, never automatic unparking.
    FOR r IN
      SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
             array_agg(DISTINCT c.expected_pos) FILTER (WHERE c.expected_pos IS NOT NULL) AS poss,
             bool_or(c.expected_pos IS NULL) AS any_free
      FROM public.synonym_candidate_queue c
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
        AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
        AND c.dispatch_status = ANY (v_statuses)
      GROUP BY 1, 2
      ORDER BY 1, 2
    LOOP
      IF r.kind = 'expression' THEN
        SELECT x.id, x.normalized_key, x.verification_status INTO v_card
        FROM public.expression_catalog x WHERE x.normalized_key = r.norm
        ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
        IF NOT FOUND THEN
          -- as d10_synonym_dispatch_v1: an expression not in the catalog goes to the expression resolver first
          v_resolution := NULL;
          SELECT x.status INTO v_resolution FROM public.synonym_expression_resolution_v1 x WHERE x.norm_text=r.norm;
          UPDATE public.synonym_candidate_queue c SET
            dispatch_status = CASE WHEN v_resolution = 'explanation' THEN 'not_dispatchable' ELSE 'awaiting_parent' END,
            stage1_status = CASE WHEN v_resolution = 'explanation' THEN 'rejected' ELSE 'awaiting_target_resolution' END,
            verification_evidence = CASE WHEN v_resolution = 'explanation'
              THEN c.verification_evidence || jsonb_build_object('stage_a',
                jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver'))
              -- C-1114-07: owned by this job (the resolver answer comes back here)
              ELSE c.verification_evidence || jsonb_build_object('stage2_job', p_job_id) END,
            updated_at = now()
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'expression';
          v_resolver := v_resolver + 1;
          CONTINUE;
        END IF;
        IF EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                   WHERE o.job_id = p_job_id AND o.expression_id = v_card.id) THEN
          v_existing := v_existing + 1;
        ELSE
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (p_job_id, v_card.id, NULL, r.norm, r.norm, v_card.normalized_key, r.norm,
            'expression', 'expression', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
              'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'expression_in_catalog', true))
          RETURNING id INTO v_item;
          INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
          VALUES (v_item, p_job_id, 'synonym', r.norm, 'expression');
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT p_job_id, v_item, NULL, s, 'lemma', v_card.normalized_key, r.norm, 'expression', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END IF;
      ELSE
        SELECT count(*) INTO v_known FROM public.lexemes l
        WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = ''
          AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
        IF v_known = 0 AND coalesce(cardinality(r.poss), 0) > 0 THEN
          -- C-1114-07: a Bokmål synonym word without a card: one item per part of speech of its source
          FOREACH v_wpos IN ARRAY r.poss LOOP
            SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.norm, 'lexeme', NULL, NULL,
              v_wpos, 'synonym');
            IF v_add.o_added THEN v_items := v_items + 1; ELSE v_existing := v_existing + 1; END IF;
          END LOOP;
        ELSIF v_known = 0 THEN
          -- as d10_synonym_dispatch_v1: a word without a card goes to the resolver (its Ordbøkene articles)
          UPDATE public.synonym_candidate_queue c SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now(),
            verification_evidence = c.verification_evidence || jsonb_build_object('stage2_job', p_job_id)
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'lexeme';
          v_resolver := v_resolver + 1;
          CONTINUE;
        ELSE
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (r.any_free OR coalesce(cardinality(r.poss), 0) = 0 OR l.pos = ANY (r.poss)
                 OR NOT EXISTS (SELECT 1 FROM public.lexemes l2
                   WHERE lower(btrim(l2.lemma)) = r.norm AND coalesce(l2.homograph_key, '') = ''
                     AND l2.pos = ANY (r.poss)))
          ORDER BY l.pos, l.id
        LOOP
          IF EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                     WHERE o.job_id = p_job_id
                       AND (o.lexeme_id = v_card.id OR o.result_summary->>'resolved_lexeme_id' = v_card.id::text)) THEN
            v_existing := v_existing + 1;
            CONTINUE;
          END IF;
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (p_job_id, NULL, NULL, r.norm, r.norm, lower(btrim(v_card.lemma)), r.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
              'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
          VALUES (v_item, p_job_id, 'synonym', r.norm, 'lexeme');
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT p_job_id, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), r.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
        END IF;
      END IF;

      -- the target is processed in THIS job (child_job_id = this job); d10_synonym_after_job_v1 records it at the end
      UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job', child_job_id = p_job_id,
        dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
        verification_evidence = (coalesce(c.verification_evidence, '{}'::jsonb) - 'force_dispatch_job')
          || jsonb_build_object('in_job_stage2', p_job_id, 'in_job_stage2_from', c.dispatch_status)
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
        AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
        AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = r.kind;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_cands := v_cands + v_n;
      v_targets := v_targets + 1;
    END LOOP;
  END IF;

  PERFORM public.d10_job_stage2_pull_v1(p_job_id,true);
  v_result := jsonb_build_object('collected_naob', v_collected, 'bm', v_bm,
    'pipeline_enabled', v_cfg.pipeline_enabled, 'targets', v_targets, 'candidates', v_cands,
    'items_added', v_items, 'already_in_job', v_existing, 'to_resolver', 0, 'deferred_to_manual', v_resolver, 'membership_frozen', true);
  UPDATE public.lexeme_processing_jobs j SET
    total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
    summary = coalesce(j.summary, '{}'::jsonb) || jsonb_build_object('stage2_synonyms_at', now(),
      'stage2_synonyms', v_result),
    updated_at = now()
  WHERE j.id = p_job_id;
  RETURN jsonb_build_object('ok', true) || v_result;
END
$function$
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_job_stage2_synonyms_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-05 (decided 14.11.2026): called once by pipeline-supervisor when stage 1 of a job is completed
-- (summary.job_stage = 2 already written). Collects the synonyms of the stage-1 items (NAOB for expressions,
-- Bokmålsordboka for every part of speech of the words, POS clones included) and adds their targets as items of
-- THE SAME job; they go through the full chain in stage 2 and create nothing themselves (d10_item_stage2_v1).
--  * word with cards: the main card of the source's part of speech (expected_pos, Bokmål); a NAOB candidate has
--    no part of speech -> every main card of the word (as the child job did); no card of that part of speech ->
--    every main card;
--  * expression in the catalog: one item;
--  * already an item of this job (a stage-1 word): no new item, the candidate counts as processed here;
--  * C-1114-07: Bokmål word without a card -> item of this job with the part of speech of its source (expected_pos);
--    NAOB word without a card / expression not in the catalog -> the resolver, the candidate is OWNED by this job
--    (verification_evidence.stage2_job) and d10_job_stage2_pull_v1 takes the answer into this job.
-- Idempotent (summary.stage2_synonyms_at). Synonym pipeline off -> only collected, nothing added.
DECLARE
  v_job public.lexeme_processing_jobs%rowtype;
  v_cfg public.synonym_pipeline_config%rowtype;
  v_collected integer := 0;
  v_bm jsonb := '{}'::jsonb;
  r record;
  v_card record;
  v_item uuid;
  v_known integer;
  v_resolution text;
  v_items integer := 0;
  v_targets integer := 0;
  v_existing integer := 0;
  v_resolver integer := 0;
  v_cands integer := 0;
  v_n integer;
  v_statuses constant text[] := ARRAY['pending', 'enrichment_done', 'skipped_ready', 'in_child_job'];
  v_result jsonb;
  v_wpos text;
  v_add record;
BEGIN
  SELECT * INTO v_job FROM public.lexeme_processing_jobs WHERE id = p_job_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;
  IF coalesce(v_job.input_type, '') = 'synonym_candidate' THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'synonym_child_job');
  END IF;
  IF coalesce(v_job.summary, '{}'::jsonb) ? 'stage2_synonyms_at' THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'already_done', 'stage2_synonyms', v_job.summary->'stage2_synonyms');
  END IF;
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  -- the same lock as d10_synonym_dispatch_v1: the global dispatcher cannot take the fresh 'pending' candidates
  -- of this job between their collection and their injection here
  PERFORM pg_advisory_xact_lock(20261027, 2);

  v_collected := public.d10_synonym_collect_job_v1(p_job_id);
  BEGIN
    v_bm := public.d10_synonym_bm_collect_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_bm := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;

  IF v_cfg.pipeline_enabled THEN
    -- C-1114-09: a synonym parked by an earlier analysis (stage2_unfinished) and collected again now is processed
    -- again from the start (the resolver row decides whether it has to look it up again)
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'pending', stage1_status = 'candidate',
      verification_evidence = (c.verification_evidence - 'stage2_unfinished' - 'stage2_unfinished_at'
        - 'stage2_unfinished_reason') || jsonb_build_object('stage2_unparked', p_job_id),
      updated_at = now()
    WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
      AND c.dispatch_status = 'awaiting_parent' AND c.verification_evidence ? 'stage2_unfinished';
    FOR r IN
      SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
             array_agg(DISTINCT c.expected_pos) FILTER (WHERE c.expected_pos IS NOT NULL) AS poss,
             bool_or(c.expected_pos IS NULL) AS any_free
      FROM public.synonym_candidate_queue c
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
        AND c.dispatch_status = ANY (v_statuses)
      GROUP BY 1, 2
      ORDER BY 1, 2
    LOOP
      IF r.kind = 'expression' THEN
        SELECT x.id, x.normalized_key, x.verification_status INTO v_card
        FROM public.expression_catalog x WHERE x.normalized_key = r.norm
        ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
        IF NOT FOUND THEN
          -- as d10_synonym_dispatch_v1: an expression not in the catalog goes to the expression resolver first
          v_resolution := NULL;
          INSERT INTO public.synonym_expression_resolution_v1 AS x (norm_text, status)
          VALUES (r.norm, 'queued')
          ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', attempts = 0, rounds = 0,
            next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
          WHERE x.status IN ('failed', 'resolved')
          RETURNING x.status INTO v_resolution;
          IF v_resolution IS NULL THEN
            SELECT x.status INTO v_resolution FROM public.synonym_expression_resolution_v1 x WHERE x.norm_text = r.norm;
          END IF;
          UPDATE public.synonym_candidate_queue c SET
            dispatch_status = CASE WHEN v_resolution = 'explanation' THEN 'not_dispatchable' ELSE 'awaiting_parent' END,
            stage1_status = CASE WHEN v_resolution = 'explanation' THEN 'rejected' ELSE 'awaiting_target_resolution' END,
            verification_evidence = CASE WHEN v_resolution = 'explanation'
              THEN c.verification_evidence || jsonb_build_object('stage_a',
                jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver'))
              -- C-1114-07: owned by this job (the resolver answer comes back here)
              ELSE c.verification_evidence || jsonb_build_object('stage2_job', p_job_id) END,
            updated_at = now()
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'expression';
          v_resolver := v_resolver + 1;
          CONTINUE;
        END IF;
        IF EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                   WHERE o.job_id = p_job_id AND o.expression_id = v_card.id) THEN
          v_existing := v_existing + 1;
        ELSE
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (p_job_id, v_card.id, NULL, r.norm, r.norm, v_card.normalized_key, r.norm,
            'expression', 'expression', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
              'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'expression_in_catalog', true))
          RETURNING id INTO v_item;
          INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
          VALUES (v_item, p_job_id, 'synonym', r.norm, 'expression');
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT p_job_id, v_item, NULL, s, 'lemma', v_card.normalized_key, r.norm, 'expression', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END IF;
      ELSE
        SELECT count(*) INTO v_known FROM public.lexemes l
        WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = ''
          AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
        IF v_known = 0 AND coalesce(cardinality(r.poss), 0) > 0 THEN
          -- C-1114-07: a Bokmål synonym word without a card: one item per part of speech of its source
          FOREACH v_wpos IN ARRAY r.poss LOOP
            SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.norm, 'lexeme', NULL, NULL,
              v_wpos, 'synonym');
            IF v_add.o_added THEN v_items := v_items + 1; ELSE v_existing := v_existing + 1; END IF;
          END LOOP;
        ELSIF v_known = 0 THEN
          -- as d10_synonym_dispatch_v1: a word without a card goes to the resolver (its Ordbøkene articles)
          INSERT INTO public.synonym_expression_resolution_v1 AS x (norm_text, status, kind)
          VALUES (r.norm, 'queued', 'word')
          ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', kind = 'word', attempts = 0, rounds = 0,
            next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
          WHERE x.status IN ('failed', 'resolved');
          UPDATE public.synonym_candidate_queue c SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now(),
            verification_evidence = c.verification_evidence || jsonb_build_object('stage2_job', p_job_id)
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'lexeme';
          v_resolver := v_resolver + 1;
          CONTINUE;
        ELSE
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (r.any_free OR coalesce(cardinality(r.poss), 0) = 0 OR l.pos = ANY (r.poss)
                 OR NOT EXISTS (SELECT 1 FROM public.lexemes l2
                   WHERE lower(btrim(l2.lemma)) = r.norm AND coalesce(l2.homograph_key, '') = ''
                     AND l2.pos = ANY (r.poss)))
          ORDER BY l.pos, l.id
        LOOP
          IF EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                     WHERE o.job_id = p_job_id
                       AND (o.lexeme_id = v_card.id OR o.result_summary->>'resolved_lexeme_id' = v_card.id::text)) THEN
            v_existing := v_existing + 1;
            CONTINUE;
          END IF;
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (p_job_id, NULL, NULL, r.norm, r.norm, lower(btrim(v_card.lemma)), r.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
              'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
          VALUES (v_item, p_job_id, 'synonym', r.norm, 'lexeme');
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT p_job_id, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), r.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
        END IF;
      END IF;

      -- the target is processed in THIS job (child_job_id = this job); d10_synonym_after_job_v1 records it at the end
      UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job', child_job_id = p_job_id,
        dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
        verification_evidence = (coalesce(c.verification_evidence, '{}'::jsonb) - 'force_dispatch_job')
          || jsonb_build_object('in_job_stage2', p_job_id, 'in_job_stage2_from', c.dispatch_status)
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
        AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = r.kind;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_cands := v_cands + v_n;
      v_targets := v_targets + 1;
    END LOOP;
  END IF;

  v_result := jsonb_build_object('collected_naob', v_collected, 'bm', v_bm,
    'pipeline_enabled', v_cfg.pipeline_enabled, 'targets', v_targets, 'candidates', v_cands,
    'items_added', v_items, 'already_in_job', v_existing, 'to_resolver', v_resolver);
  UPDATE public.lexeme_processing_jobs j SET
    total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
    summary = coalesce(j.summary, '{}'::jsonb) || jsonb_build_object('stage2_synonyms_at', now(),
      'stage2_synonyms', v_result),
    updated_at = now()
  WHERE j.id = p_job_id;
  RETURN jsonb_build_object('ok', true) || v_result;
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112211_FUNCTION_CHANGED: d10_job_stage2_synonyms_v1'; END IF;
INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('function:d10_job_stage2_synonyms_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_job_stage2_synonyms_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-05 (decided 14.11.2026): called once by pipeline-supervisor when stage 1 of a job is completed
-- (summary.job_stage = 2 already written). Collects the synonyms of the stage-1 items (NAOB for expressions,
-- Bokmålsordboka for every part of speech of the words, POS clones included) and adds their targets as items of
-- THE SAME job; they go through the full chain in stage 2 and create nothing themselves (d10_item_stage2_v1).
--  * word with cards: the main card of the source's part of speech (expected_pos, Bokmål); a NAOB candidate has
--    no part of speech -> every main card of the word (as the child job did); no card of that part of speech ->
--    every main card;
--  * expression in the catalog: one item;
--  * already an item of this job (a stage-1 word): no new item, the candidate counts as processed here;
--  * C-1114-07: Bokmål word without a card -> item of this job with the part of speech of its source (expected_pos);
--    NAOB word without a card / expression not in the catalog -> the resolver, the candidate is OWNED by this job
--    (verification_evidence.stage2_job) and d10_job_stage2_pull_v1 takes the answer into this job.
-- Idempotent (summary.stage2_synonyms_at). Synonym pipeline off -> only collected, nothing added.
DECLARE
  v_job public.lexeme_processing_jobs%rowtype;
  v_cfg public.synonym_pipeline_config%rowtype;
  v_collected integer := 0;
  v_bm jsonb := '{}'::jsonb;
  r record;
  v_card record;
  v_item uuid;
  v_known integer;
  v_resolution text;
  v_items integer := 0;
  v_targets integer := 0;
  v_existing integer := 0;
  v_resolver integer := 0;
  v_cands integer := 0;
  v_n integer;
  v_statuses constant text[] := ARRAY['pending', 'enrichment_done', 'skipped_ready', 'in_child_job'];
  v_result jsonb;
  v_wpos text;
  v_add record;
BEGIN
  SELECT * INTO v_job FROM public.lexeme_processing_jobs WHERE id = p_job_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;
  IF coalesce(v_job.input_type, '') = 'synonym_candidate' THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'synonym_child_job');
  END IF;
  IF coalesce(v_job.summary, '{}'::jsonb) ? 'stage2_synonyms_at' THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'already_done', 'stage2_synonyms', v_job.summary->'stage2_synonyms');
  END IF;
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  -- the same lock as d10_synonym_dispatch_v1: the global dispatcher cannot take the fresh 'pending' candidates
  -- of this job between their collection and their injection here
  PERFORM pg_advisory_xact_lock(20261027, 2);

  v_collected := public.d10_synonym_collect_job_v1(p_job_id);
  BEGIN
    v_bm := public.d10_synonym_bm_collect_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_bm := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;

  IF v_cfg.pipeline_enabled THEN
    -- C-1122-11: parked synonyms require an explicit manual run, never automatic unparking.
    FOR r IN
      SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
             array_agg(DISTINCT c.expected_pos) FILTER (WHERE c.expected_pos IS NOT NULL) AS poss,
             bool_or(c.expected_pos IS NULL) AS any_free
      FROM public.synonym_candidate_queue c
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
        AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
        AND c.dispatch_status = ANY (v_statuses)
      GROUP BY 1, 2
      ORDER BY 1, 2
    LOOP
      IF r.kind = 'expression' THEN
        SELECT x.id, x.normalized_key, x.verification_status INTO v_card
        FROM public.expression_catalog x WHERE x.normalized_key = r.norm
        ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
        IF NOT FOUND THEN
          -- as d10_synonym_dispatch_v1: an expression not in the catalog goes to the expression resolver first
          v_resolution := NULL;
          SELECT x.status INTO v_resolution FROM public.synonym_expression_resolution_v1 x WHERE x.norm_text=r.norm;
          UPDATE public.synonym_candidate_queue c SET
            dispatch_status = CASE WHEN v_resolution = 'explanation' THEN 'not_dispatchable' ELSE 'awaiting_parent' END,
            stage1_status = CASE WHEN v_resolution = 'explanation' THEN 'rejected' ELSE 'awaiting_target_resolution' END,
            verification_evidence = CASE WHEN v_resolution = 'explanation'
              THEN c.verification_evidence || jsonb_build_object('stage_a',
                jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver'))
              -- C-1114-07: owned by this job (the resolver answer comes back here)
              ELSE c.verification_evidence || jsonb_build_object('stage2_job', p_job_id) END,
            updated_at = now()
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'expression';
          v_resolver := v_resolver + 1;
          CONTINUE;
        END IF;
        IF EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                   WHERE o.job_id = p_job_id AND o.expression_id = v_card.id) THEN
          v_existing := v_existing + 1;
        ELSE
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (p_job_id, v_card.id, NULL, r.norm, r.norm, v_card.normalized_key, r.norm,
            'expression', 'expression', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
              'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'expression_in_catalog', true))
          RETURNING id INTO v_item;
          INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
          VALUES (v_item, p_job_id, 'synonym', r.norm, 'expression');
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT p_job_id, v_item, NULL, s, 'lemma', v_card.normalized_key, r.norm, 'expression', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END IF;
      ELSE
        SELECT count(*) INTO v_known FROM public.lexemes l
        WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = ''
          AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
        IF v_known = 0 AND coalesce(cardinality(r.poss), 0) > 0 THEN
          -- C-1114-07: a Bokmål synonym word without a card: one item per part of speech of its source
          FOREACH v_wpos IN ARRAY r.poss LOOP
            SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.norm, 'lexeme', NULL, NULL,
              v_wpos, 'synonym');
            IF v_add.o_added THEN v_items := v_items + 1; ELSE v_existing := v_existing + 1; END IF;
          END LOOP;
        ELSIF v_known = 0 THEN
          -- as d10_synonym_dispatch_v1: a word without a card goes to the resolver (its Ordbøkene articles)
          UPDATE public.synonym_candidate_queue c SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now(),
            verification_evidence = c.verification_evidence || jsonb_build_object('stage2_job', p_job_id)
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'lexeme';
          v_resolver := v_resolver + 1;
          CONTINUE;
        ELSE
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (r.any_free OR coalesce(cardinality(r.poss), 0) = 0 OR l.pos = ANY (r.poss)
                 OR NOT EXISTS (SELECT 1 FROM public.lexemes l2
                   WHERE lower(btrim(l2.lemma)) = r.norm AND coalesce(l2.homograph_key, '') = ''
                     AND l2.pos = ANY (r.poss)))
          ORDER BY l.pos, l.id
        LOOP
          IF EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                     WHERE o.job_id = p_job_id
                       AND (o.lexeme_id = v_card.id OR o.result_summary->>'resolved_lexeme_id' = v_card.id::text)) THEN
            v_existing := v_existing + 1;
            CONTINUE;
          END IF;
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (p_job_id, NULL, NULL, r.norm, r.norm, lower(btrim(v_card.lemma)), r.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
              'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
          VALUES (v_item, p_job_id, 'synonym', r.norm, 'lexeme');
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT p_job_id, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), r.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
        END IF;
      END IF;

      -- the target is processed in THIS job (child_job_id = this job); d10_synonym_after_job_v1 records it at the end
      UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job', child_job_id = p_job_id,
        dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
        verification_evidence = (coalesce(c.verification_evidence, '{}'::jsonb) - 'force_dispatch_job')
          || jsonb_build_object('in_job_stage2', p_job_id, 'in_job_stage2_from', c.dispatch_status)
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
        AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
        AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = r.kind;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_cands := v_cands + v_n;
      v_targets := v_targets + 1;
    END LOOP;
  END IF;

  PERFORM public.d10_job_stage2_pull_v1(p_job_id,true);
  v_result := jsonb_build_object('collected_naob', v_collected, 'bm', v_bm,
    'pipeline_enabled', v_cfg.pipeline_enabled, 'targets', v_targets, 'candidates', v_cands,
    'items_added', v_items, 'already_in_job', v_existing, 'to_resolver', 0, 'deferred_to_manual', v_resolver, 'membership_frozen', true);
  UPDATE public.lexeme_processing_jobs j SET
    total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
    summary = coalesce(j.summary, '{}'::jsonb) || jsonb_build_object('stage2_synonyms_at', now(),
      'stage2_synonyms', v_result),
    updated_at = now()
  WHERE j.id = p_job_id;
  RETURN jsonb_build_object('ok', true) || v_result;
END
$function$
$new$; END $guard$;

DO $guard$ DECLARE d text; oid_now oid; BEGIN
SELECT p.oid INTO STRICT oid_now FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='d10_expr_resolver_lease_v1';
d:=replace(pg_get_functiondef(oid_now),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_expr_resolver_lease_v1(p_limit integer DEFAULT 5)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_rows jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(20261029, 1);
  UPDATE public.synonym_expression_resolution_v1 r SET status = 'queued', updated_at = now()
  WHERE r.status = 'parent_waiting'
    AND (r.parent_job_id IS NULL OR EXISTS (
      SELECT 1 FROM public.lexeme_processing_jobs j
      WHERE j.id = r.parent_job_id AND j.status IN ('completed', 'needs_manual_review', 'failed', 'cancelled'))
      -- C-1114-07: the head word is an item of stage 2 of a running job: its Ordbøkene chain has run
      OR EXISTS (SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE r.evidence ? 'stage2_head_item' AND e.job_id = r.parent_job_id
          AND e.item_id::text = r.evidence->>'stage2_head_item' AND e.chain = 'ordbokene'
          AND e.status IN ('done', 'no_data')));

  WITH picked AS (
    SELECT r.norm_text FROM public.synonym_expression_resolution_v1 r
    WHERE (r.status = 'queued'
       OR (r.status = 'retry_wait' AND coalesce(r.next_attempt_at, now()) <= now())
       OR (r.status = 'processing' AND r.lease_until <= now()))
      AND NOT (
        EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.source_active AND c.origin_depth=0
          AND lower(btrim(c.target_text))=r.norm_text AND c.verification_evidence ? 'stage2_unfinished')
        AND NOT EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.source_active AND c.origin_depth=0
          AND lower(btrim(c.target_text))=r.norm_text AND c.dispatch_status IN ('pending','awaiting_parent')
          AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished'))
      )
    ORDER BY r.updated_at
    LIMIT least(greatest(coalesce(p_limit, 5), 1), 20)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE public.synonym_expression_resolution_v1 r
    SET status = 'processing', lease_token = gen_random_uuid(), lease_until = now() + interval '5 minutes',
        attempts = r.attempts + 1, updated_at = now()
    FROM picked WHERE r.norm_text = picked.norm_text
    RETURNING r.norm_text, r.lease_token, r.rounds, r.attempts, r.kind
  )
  SELECT coalesce(jsonb_agg(to_jsonb(upd)), '[]'::jsonb) INTO v_rows FROM upd;
  RETURN jsonb_build_object('ok', true, 'rows', v_rows);
END
$function$
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_expr_resolver_lease_v1(p_limit integer DEFAULT 5)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_rows jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(20261029, 1);
  UPDATE public.synonym_expression_resolution_v1 r SET status = 'queued', updated_at = now()
  WHERE r.status = 'parent_waiting'
    AND (r.parent_job_id IS NULL OR EXISTS (
      SELECT 1 FROM public.lexeme_processing_jobs j
      WHERE j.id = r.parent_job_id AND j.status IN ('completed', 'needs_manual_review', 'failed', 'cancelled'))
      -- C-1114-07: the head word is an item of stage 2 of a running job: its Ordbøkene chain has run
      OR EXISTS (SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE r.evidence ? 'stage2_head_item' AND e.job_id = r.parent_job_id
          AND e.item_id::text = r.evidence->>'stage2_head_item' AND e.chain = 'ordbokene'
          AND e.status IN ('done', 'no_data')));

  WITH picked AS (
    SELECT r.norm_text FROM public.synonym_expression_resolution_v1 r
    WHERE r.status = 'queued'
       OR (r.status = 'retry_wait' AND coalesce(r.next_attempt_at, now()) <= now())
       OR (r.status = 'processing' AND r.lease_until <= now())
    ORDER BY r.updated_at
    LIMIT least(greatest(coalesce(p_limit, 5), 1), 20)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE public.synonym_expression_resolution_v1 r
    SET status = 'processing', lease_token = gen_random_uuid(), lease_until = now() + interval '5 minutes',
        attempts = r.attempts + 1, updated_at = now()
    FROM picked WHERE r.norm_text = picked.norm_text
    RETURNING r.norm_text, r.lease_token, r.rounds, r.attempts, r.kind
  )
  SELECT coalesce(jsonb_agg(to_jsonb(upd)), '[]'::jsonb) INTO v_rows FROM upd;
  RETURN jsonb_build_object('ok', true, 'rows', v_rows);
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112211_FUNCTION_CHANGED: d10_expr_resolver_lease_v1'; END IF;
INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('function:d10_expr_resolver_lease_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_expr_resolver_lease_v1(p_limit integer DEFAULT 5)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_rows jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(20261029, 1);
  UPDATE public.synonym_expression_resolution_v1 r SET status = 'queued', updated_at = now()
  WHERE r.status = 'parent_waiting'
    AND (r.parent_job_id IS NULL OR EXISTS (
      SELECT 1 FROM public.lexeme_processing_jobs j
      WHERE j.id = r.parent_job_id AND j.status IN ('completed', 'needs_manual_review', 'failed', 'cancelled'))
      -- C-1114-07: the head word is an item of stage 2 of a running job: its Ordbøkene chain has run
      OR EXISTS (SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE r.evidence ? 'stage2_head_item' AND e.job_id = r.parent_job_id
          AND e.item_id::text = r.evidence->>'stage2_head_item' AND e.chain = 'ordbokene'
          AND e.status IN ('done', 'no_data')));

  WITH picked AS (
    SELECT r.norm_text FROM public.synonym_expression_resolution_v1 r
    WHERE (r.status = 'queued'
       OR (r.status = 'retry_wait' AND coalesce(r.next_attempt_at, now()) <= now())
       OR (r.status = 'processing' AND r.lease_until <= now()))
      AND NOT (
        EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.source_active AND c.origin_depth=0
          AND lower(btrim(c.target_text))=r.norm_text AND c.verification_evidence ? 'stage2_unfinished')
        AND NOT EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.source_active AND c.origin_depth=0
          AND lower(btrim(c.target_text))=r.norm_text AND c.dispatch_status IN ('pending','awaiting_parent')
          AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished'))
      )
    ORDER BY r.updated_at
    LIMIT least(greatest(coalesce(p_limit, 5), 1), 20)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE public.synonym_expression_resolution_v1 r
    SET status = 'processing', lease_token = gen_random_uuid(), lease_until = now() + interval '5 minutes',
        attempts = r.attempts + 1, updated_at = now()
    FROM picked WHERE r.norm_text = picked.norm_text
    RETURNING r.norm_text, r.lease_token, r.rounds, r.attempts, r.kind
  )
  SELECT coalesce(jsonb_agg(to_jsonb(upd)), '[]'::jsonb) INTO v_rows FROM upd;
  RETURN jsonb_build_object('ok', true, 'rows', v_rows);
END
$function$
$new$; END $guard$;

DO $guard$ DECLARE d text; oid_now oid; BEGIN
SELECT p.oid INTO STRICT oid_now FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='d10_resolution_owned_v1';
d:=replace(pg_get_functiondef(oid_now),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_resolution_owned_v1(p_norm text, p_kind text)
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
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_resolution_owned_v1(p_norm text, p_kind text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1114-07: a resolver answer for this text belongs to stage 2 of a job (d10_job_stage2_pull_v1 takes it)
  SELECT EXISTS (SELECT 1 FROM public.synonym_candidate_queue c
                 WHERE c.dispatch_status = 'awaiting_parent' AND c.origin_depth = 0 AND c.target_kind = p_kind
                   AND lower(btrim(c.target_text)) = p_norm AND c.verification_evidence ?| ARRAY['stage2_job', 'stage2_unfinished']);  -- C-1114-09: parked too
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112211_FUNCTION_CHANGED: d10_resolution_owned_v1'; END IF;
INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('function:d10_resolution_owned_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_resolution_owned_v1(p_norm text, p_kind text)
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
$new$; END $guard$;

DO $guard$ DECLARE d text; oid_now oid; BEGIN
SELECT p.oid INTO STRICT oid_now FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='d10_synonym_dispatch_v1';
d:=replace(pg_get_functiondef(oid_now),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_synonym_dispatch_v1(p_exclude_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg public.synonym_pipeline_config%rowtype;
  v_job uuid;
  v_user text;
  v_target record;
  v_card record;
  v_item uuid;
  v_items integer := 0;
  v_targets integer := 0;
  v_ready integer := 0;
  v_not integer := 0;
  v_pos integer := 0;
  v_unready integer;
  v_today integer;
  v_in_job integer := 0;
  v_jobs jsonb := '[]'::jsonb;
  v_known integer;
  v_in_catalog boolean := true;
  v_new_expr integer := 0;
  v_resolution text;
  v_force boolean := false;
  v_active integer := 0;
  v_accepted constant text[] := ARRAY['multi_source','usage_verified','authoritative','verified',
    'source_verified','multi_source_verified'];
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  IF NOT v_cfg.pipeline_enabled THEN RETURN jsonb_build_object('ok', true, 'dispatched', false, 'reason', 'pipeline_disabled'); END IF;
  PERFORM pg_advisory_xact_lock(20261027, 2);

  -- agreed 27.10.2026: no wait for another active child job. A target that
  -- already waits in an active child job is joined to it (no second item for
  -- the same word). dispatcher_batch_size targets per child job; the daily
  -- limit is checked before each new child job.
  SELECT count(*) INTO v_today FROM public.lexeme_processing_jobs j
  WHERE j.input_type = 'synonym_candidate' AND j.created_at > now() - interval '24 hours';
  -- D10_synonym_concurrency_v1 (02.11.2026, agreed): max_concurrent_jobs is applied. Child jobs still running
  -- (not finished, not the job that is just ending, started in the last 6 h so a lost job cannot block forever)
  -- count; a new child job is opened only while fewer than max_concurrent_jobs run. Targets that do not fit stay
  -- 'pending' and are dispatched by a later call (maintenance tick, end of a child job).
  -- D10_synonym_active_by_stage_v1 (12.11.2026): "still running" = the supervisor has not finished the job. The item
  -- recalculation sets status 'done' and finished_at as soon as all items are done, while the supervisor still runs
  -- the enrichment chains - such a job was not counted and a second child job was opened (804908df + d5f060c0).
  SELECT count(*) INTO v_active FROM public.lexeme_processing_jobs j
  LEFT JOIN public.pipeline_supervisor_state s ON s.job_id = j.id
  WHERE j.input_type = 'synonym_candidate'
    AND coalesce(j.status, '') NOT IN ('completed', 'needs_manual_review', 'failed', 'cancelled')
    AND coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
    AND j.id IS DISTINCT FROM p_exclude_job_id AND j.created_at > now() - interval '6 hours';

  FOR v_target IN
    SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind, min(c.created_at) AS first_at
    FROM public.synonym_candidate_queue c
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
    GROUP BY 1, 2
    ORDER BY 3, 1
  LOOP
    -- the same target already waits in an active child job: join it
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job',
      child_job_id = o.child_job_id, dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      verification_evidence = CASE WHEN c.verification_evidence ? 'force_dispatch_job'
        THEN (c.verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', o.child_job_id)
        ELSE c.verification_evidence END
    FROM (SELECT c2.child_job_id FROM public.synonym_candidate_queue c2
          JOIN public.lexeme_processing_jobs j2 ON j2.id = c2.child_job_id
          LEFT JOIN public.pipeline_supervisor_state s2 ON s2.job_id = j2.id
          WHERE c2.dispatch_status = 'in_child_job' AND lower(btrim(c2.target_text)) = v_target.norm
            AND c2.child_job_id IS DISTINCT FROM p_exclude_job_id  -- the job that is just ending
            AND c2.target_kind = v_target.kind
            AND (s2.stage IS NULL OR s2.stage NOT IN ('done','needs_manual_review'))
          ORDER BY c2.dispatched_at LIMIT 1) o
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind;
    IF FOUND THEN CONTINUE; END IF;

    -- D10_synonym_force_dispatch_v1: a target sent again by a text analysis is processed even when it is ready
    v_force := EXISTS (SELECT 1 FROM public.synonym_candidate_queue c
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
        AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind
        AND c.verification_evidence ? 'force_dispatch_job');

    IF v_target.kind = 'expression' THEN
      SELECT x.id, x.normalized_key, x.verification_status INTO v_card
      FROM public.expression_catalog x WHERE x.normalized_key = v_target.norm
      ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
      v_in_catalog := FOUND;
      IF NOT v_in_catalog THEN
        -- D10 29.10.2026 (agreed, variant A): an expression that is not in the
        -- catalog first goes to the expression resolver (synonym-verifier):
        -- Ordbøkene phrase search -> its own article -> the head word article
        -- (referers) -> the expressions of that article are extracted by the
        -- existing ordbokene chain -> the expression comes back here as a
        -- catalog entry. Not found in Ordbøkene -> NAOB explanation.
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status)
        VALUES (v_target.norm, 'queued')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved')
        RETURNING r.status INTO v_resolution;
        IF v_resolution IS NULL THEN
          SELECT r.status INTO v_resolution FROM public.synonym_expression_resolution_v1 r WHERE r.norm_text = v_target.norm;
        END IF;
        IF v_resolution = 'explanation' THEN
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'not_dispatchable', stage1_status = 'rejected',
            verification_evidence = verification_evidence || jsonb_build_object('stage_a',
              jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver')),
            updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        ELSE
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        END IF;
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      ELSIF coalesce(v_card.verification_status, '') = ANY (v_accepted) AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'expression'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
    ELSE
      -- a word: main cards with a known part of speech; ready when none of
      -- them needs work (active + accepted verification)
      SELECT count(*) FILTER (WHERE NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted))),
             count(*)
        INTO v_unready, v_known
      FROM public.lexemes l
      WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.homograph_key, '') = ''
        AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
      IF v_known > 0 AND v_unready = 0 AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'lexeme'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
      IF v_known = 0 THEN
        -- D10 29.10.2026 (agreed): a word that has no card yet first goes to the
        -- resolver, which reads its Ordbøkene articles: one item per part of
        -- speech found (was: one item without part of speech -> the gate stopped
        -- it with unknown_pos_requires_review: feste, overstå, rangle).
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status, kind)
        VALUES (v_target.norm, 'queued', 'word')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', kind = 'word', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved');
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
          stage1_status = 'awaiting_target_resolution', updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      END IF;
    END IF;

    -- a full child job is closed; the next target opens a new one
    IF v_job IS NOT NULL AND v_in_job >= v_cfg.dispatcher_batch_size THEN
      PERFORM public.d10_synonym_close_child_job_v1(v_job);
      v_jobs := v_jobs || to_jsonb(v_job);
      v_job := NULL;
      v_in_job := 0;
    END IF;
    -- the child job is created with the first target that needs work
    IF v_job IS NULL THEN
      EXIT WHEN v_today >= v_cfg.daily_job_limit;
      EXIT WHEN v_active >= v_cfg.max_concurrent_jobs;
      v_today := v_today + 1;
      v_active := v_active + 1;
      SELECT j.user_id INTO v_user FROM public.synonym_candidate_queue c
      JOIN public.lexeme_processing_jobs j ON j.id = c.source_job_id
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND lower(btrim(c.target_text)) = v_target.norm
      ORDER BY c.created_at LIMIT 1;
      INSERT INTO public.lexeme_processing_jobs (user_id, input_type, input_text, status,
        total_items, done_items, partial_items, failed_items, skipped_items, summary, created_at, updated_at)
      VALUES (v_user, 'synonym_candidate', '', 'pending', 0, 0, 0, 0, 0,
        jsonb_build_object('created_by', 'd10_synonym_dispatch_v1', 'origin_type', 'synonym_candidate',
          'origin_depth', 1, 'pipeline_version', v_cfg.pipeline_version,
          'ingestion_version', 'd10_synonym_child_job_v1'), now(), now())
      RETURNING id INTO v_job;
    END IF;

    IF v_target.kind = 'expression' THEN
      INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
        normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
      VALUES (v_job, CASE WHEN v_in_catalog THEN v_card.id END, NULL, v_target.norm, v_target.norm,
        CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END, v_target.norm,
        'expression', 'expression', 'pending', 'source_checks', 0, 3,
        jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
          'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
          'expression_in_catalog', v_in_catalog))
      RETURNING id INTO v_item;
      INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
        query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
      SELECT v_job, v_item, NULL, s, 'lemma', CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END,
        v_target.norm, 'expression', 'pending', 0, 3,
        '{}'::jsonb, '[]'::jsonb, 1
      FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
      v_items := v_items + 1; v_pos := v_pos + 1;
    ELSE
      -- like analyze-text for a single word: one item per known part of
      -- speech that still needs work (not the first homonym!), or one item
      -- without part of speech for a word that is not in the database yet
      IF v_known > 0 THEN
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (v_force OR NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted)))
          ORDER BY l.pos, l.id
        LOOP
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, lower(btrim(v_card.lemma)), v_target.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
              'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT v_job, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), v_target.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
      ELSE
        INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
          normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
        VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, v_target.norm, v_target.norm,
          NULL, 'token', 'pending', 'source_checks', 0, 3,
          jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
            'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1))
        RETURNING id INTO v_item;
        INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
          query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
        SELECT v_job, v_item, NULL, s, 'lemma', v_target.norm, v_target.norm, 'token', 'pending', 0, 3,
          '{}'::jsonb, '[]'::jsonb, 1
        FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
        v_items := v_items + 1;
      END IF;
      v_pos := v_pos + 1;
    END IF;

    UPDATE public.synonym_candidate_queue SET dispatch_status = 'in_child_job', child_job_id = v_job,
      dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      -- D10_synonym_force_dispatch_v1: the force mark is used once
      verification_evidence = CASE WHEN verification_evidence ? 'force_dispatch_job'
        THEN (verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', v_job)
        ELSE verification_evidence END
    WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
      AND lower(btrim(target_text)) = v_target.norm AND target_kind = v_target.kind;
    v_targets := v_targets + 1;
    v_in_job := v_in_job + 1;
  END LOOP;

  IF v_job IS NOT NULL THEN
    PERFORM public.d10_synonym_close_child_job_v1(v_job);
    v_jobs := v_jobs || to_jsonb(v_job);
  END IF;
  RETURN jsonb_build_object('ok', true, 'dispatched', jsonb_array_length(v_jobs) > 0, 'child_job_ids', v_jobs,
    'targets', v_targets, 'items', v_items, 'skipped_ready', v_ready, 'not_dispatchable', v_not, 'new_expressions', v_new_expr,
    'daily_limit_reached', v_today >= v_cfg.daily_job_limit,
    'active_child_jobs', v_active, 'max_concurrent_jobs', v_cfg.max_concurrent_jobs);
END
$function$
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_synonym_dispatch_v1(p_exclude_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg public.synonym_pipeline_config%rowtype;
  v_job uuid;
  v_user text;
  v_target record;
  v_card record;
  v_item uuid;
  v_items integer := 0;
  v_targets integer := 0;
  v_ready integer := 0;
  v_not integer := 0;
  v_pos integer := 0;
  v_unready integer;
  v_today integer;
  v_in_job integer := 0;
  v_jobs jsonb := '[]'::jsonb;
  v_known integer;
  v_in_catalog boolean := true;
  v_new_expr integer := 0;
  v_resolution text;
  v_force boolean := false;
  v_active integer := 0;
  v_accepted constant text[] := ARRAY['multi_source','usage_verified','authoritative','verified',
    'source_verified','multi_source_verified'];
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  IF NOT v_cfg.pipeline_enabled THEN RETURN jsonb_build_object('ok', true, 'dispatched', false, 'reason', 'pipeline_disabled'); END IF;
  PERFORM pg_advisory_xact_lock(20261027, 2);

  -- agreed 27.10.2026: no wait for another active child job. A target that
  -- already waits in an active child job is joined to it (no second item for
  -- the same word). dispatcher_batch_size targets per child job; the daily
  -- limit is checked before each new child job.
  SELECT count(*) INTO v_today FROM public.lexeme_processing_jobs j
  WHERE j.input_type = 'synonym_candidate' AND j.created_at > now() - interval '24 hours';
  -- D10_synonym_concurrency_v1 (02.11.2026, agreed): max_concurrent_jobs is applied. Child jobs still running
  -- (not finished, not the job that is just ending, started in the last 6 h so a lost job cannot block forever)
  -- count; a new child job is opened only while fewer than max_concurrent_jobs run. Targets that do not fit stay
  -- 'pending' and are dispatched by a later call (maintenance tick, end of a child job).
  -- D10_synonym_active_by_stage_v1 (12.11.2026): "still running" = the supervisor has not finished the job. The item
  -- recalculation sets status 'done' and finished_at as soon as all items are done, while the supervisor still runs
  -- the enrichment chains - such a job was not counted and a second child job was opened (804908df + d5f060c0).
  SELECT count(*) INTO v_active FROM public.lexeme_processing_jobs j
  LEFT JOIN public.pipeline_supervisor_state s ON s.job_id = j.id
  WHERE j.input_type = 'synonym_candidate'
    AND coalesce(j.status, '') NOT IN ('completed', 'needs_manual_review', 'failed', 'cancelled')
    AND coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
    AND j.id IS DISTINCT FROM p_exclude_job_id AND j.created_at > now() - interval '6 hours';

  FOR v_target IN
    SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind, min(c.created_at) AS first_at
    FROM public.synonym_candidate_queue c
    WHERE c.dispatch_status = 'pending' AND c.source_active AND c.origin_depth = 0
      AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
    GROUP BY 1, 2
    ORDER BY 3, 1
  LOOP
    -- the same target already waits in an active child job: join it
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job',
      child_job_id = o.child_job_id, dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      verification_evidence = CASE WHEN c.verification_evidence ? 'force_dispatch_job'
        THEN (c.verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', o.child_job_id)
        ELSE c.verification_evidence END
    FROM (SELECT c2.child_job_id FROM public.synonym_candidate_queue c2
          JOIN public.lexeme_processing_jobs j2 ON j2.id = c2.child_job_id
          LEFT JOIN public.pipeline_supervisor_state s2 ON s2.job_id = j2.id
          WHERE c2.dispatch_status = 'in_child_job' AND lower(btrim(c2.target_text)) = v_target.norm
            AND c2.child_job_id IS DISTINCT FROM p_exclude_job_id  -- the job that is just ending
            AND c2.target_kind = v_target.kind
            AND (s2.stage IS NULL OR s2.stage NOT IN ('done','needs_manual_review'))
          ORDER BY c2.dispatched_at LIMIT 1) o
    WHERE c.dispatch_status = 'pending' AND c.source_active AND c.origin_depth = 0
      AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind;
    IF FOUND THEN CONTINUE; END IF;

    -- D10_synonym_force_dispatch_v1: a target sent again by a text analysis is processed even when it is ready
    v_force := EXISTS (SELECT 1 FROM public.synonym_candidate_queue c
      WHERE c.dispatch_status = 'pending' AND c.source_active AND c.origin_depth = 0
        AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind
        AND c.verification_evidence ? 'force_dispatch_job');

    IF v_target.kind = 'expression' THEN
      SELECT x.id, x.normalized_key, x.verification_status INTO v_card
      FROM public.expression_catalog x WHERE x.normalized_key = v_target.norm
      ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
      v_in_catalog := FOUND;
      IF NOT v_in_catalog THEN
        -- D10 29.10.2026 (agreed, variant A): an expression that is not in the
        -- catalog first goes to the expression resolver (synonym-verifier):
        -- Ordbøkene phrase search -> its own article -> the head word article
        -- (referers) -> the expressions of that article are extracted by the
        -- existing ordbokene chain -> the expression comes back here as a
        -- catalog entry. Not found in Ordbøkene -> NAOB explanation.
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status)
        VALUES (v_target.norm, 'queued')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved')
        RETURNING r.status INTO v_resolution;
        IF v_resolution IS NULL THEN
          SELECT r.status INTO v_resolution FROM public.synonym_expression_resolution_v1 r WHERE r.norm_text = v_target.norm;
        END IF;
        IF v_resolution = 'explanation' THEN
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'not_dispatchable', stage1_status = 'rejected',
            verification_evidence = verification_evidence || jsonb_build_object('stage_a',
              jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver')),
            updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        ELSE
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        END IF;
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      ELSIF coalesce(v_card.verification_status, '') = ANY (v_accepted) AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'expression'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
    ELSE
      -- a word: main cards with a known part of speech; ready when none of
      -- them needs work (active + accepted verification)
      SELECT count(*) FILTER (WHERE NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted))),
             count(*)
        INTO v_unready, v_known
      FROM public.lexemes l
      WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.homograph_key, '') = ''
        AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
      IF v_known > 0 AND v_unready = 0 AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'lexeme'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
      IF v_known = 0 THEN
        -- D10 29.10.2026 (agreed): a word that has no card yet first goes to the
        -- resolver, which reads its Ordbøkene articles: one item per part of
        -- speech found (was: one item without part of speech -> the gate stopped
        -- it with unknown_pos_requires_review: feste, overstå, rangle).
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status, kind)
        VALUES (v_target.norm, 'queued', 'word')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', kind = 'word', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved');
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
          stage1_status = 'awaiting_target_resolution', updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      END IF;
    END IF;

    -- a full child job is closed; the next target opens a new one
    IF v_job IS NOT NULL AND v_in_job >= v_cfg.dispatcher_batch_size THEN
      PERFORM public.d10_synonym_close_child_job_v1(v_job);
      v_jobs := v_jobs || to_jsonb(v_job);
      v_job := NULL;
      v_in_job := 0;
    END IF;
    -- the child job is created with the first target that needs work
    IF v_job IS NULL THEN
      EXIT WHEN v_today >= v_cfg.daily_job_limit;
      EXIT WHEN v_active >= v_cfg.max_concurrent_jobs;
      v_today := v_today + 1;
      v_active := v_active + 1;
      SELECT j.user_id INTO v_user FROM public.synonym_candidate_queue c
      JOIN public.lexeme_processing_jobs j ON j.id = c.source_job_id
      WHERE c.dispatch_status = 'pending' AND lower(btrim(c.target_text)) = v_target.norm
      ORDER BY c.created_at LIMIT 1;
      INSERT INTO public.lexeme_processing_jobs (user_id, input_type, input_text, status,
        total_items, done_items, partial_items, failed_items, skipped_items, summary, created_at, updated_at)
      VALUES (v_user, 'synonym_candidate', '', 'pending', 0, 0, 0, 0, 0,
        jsonb_build_object('created_by', 'd10_synonym_dispatch_v1', 'origin_type', 'synonym_candidate',
          'origin_depth', 1, 'pipeline_version', v_cfg.pipeline_version,
          'ingestion_version', 'd10_synonym_child_job_v1'), now(), now())
      RETURNING id INTO v_job;
    END IF;

    IF v_target.kind = 'expression' THEN
      INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
        normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
      VALUES (v_job, CASE WHEN v_in_catalog THEN v_card.id END, NULL, v_target.norm, v_target.norm,
        CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END, v_target.norm,
        'expression', 'expression', 'pending', 'source_checks', 0, 3,
        jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
          'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
          'expression_in_catalog', v_in_catalog))
      RETURNING id INTO v_item;
      INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
        query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
      SELECT v_job, v_item, NULL, s, 'lemma', CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END,
        v_target.norm, 'expression', 'pending', 0, 3,
        '{}'::jsonb, '[]'::jsonb, 1
      FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
      v_items := v_items + 1; v_pos := v_pos + 1;
    ELSE
      -- like analyze-text for a single word: one item per known part of
      -- speech that still needs work (not the first homonym!), or one item
      -- without part of speech for a word that is not in the database yet
      IF v_known > 0 THEN
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (v_force OR NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted)))
          ORDER BY l.pos, l.id
        LOOP
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, lower(btrim(v_card.lemma)), v_target.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
              'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT v_job, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), v_target.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
      ELSE
        INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
          normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
        VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, v_target.norm, v_target.norm,
          NULL, 'token', 'pending', 'source_checks', 0, 3,
          jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
            'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1))
        RETURNING id INTO v_item;
        INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
          query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
        SELECT v_job, v_item, NULL, s, 'lemma', v_target.norm, v_target.norm, 'token', 'pending', 0, 3,
          '{}'::jsonb, '[]'::jsonb, 1
        FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
        v_items := v_items + 1;
      END IF;
      v_pos := v_pos + 1;
    END IF;

    UPDATE public.synonym_candidate_queue SET dispatch_status = 'in_child_job', child_job_id = v_job,
      dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      -- D10_synonym_force_dispatch_v1: the force mark is used once
      verification_evidence = CASE WHEN verification_evidence ? 'force_dispatch_job'
        THEN (verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', v_job)
        ELSE verification_evidence END
    WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
      AND lower(btrim(target_text)) = v_target.norm AND target_kind = v_target.kind;
    v_targets := v_targets + 1;
    v_in_job := v_in_job + 1;
  END LOOP;

  IF v_job IS NOT NULL THEN
    PERFORM public.d10_synonym_close_child_job_v1(v_job);
    v_jobs := v_jobs || to_jsonb(v_job);
  END IF;
  RETURN jsonb_build_object('ok', true, 'dispatched', jsonb_array_length(v_jobs) > 0, 'child_job_ids', v_jobs,
    'targets', v_targets, 'items', v_items, 'skipped_ready', v_ready, 'not_dispatchable', v_not, 'new_expressions', v_new_expr,
    'daily_limit_reached', v_today >= v_cfg.daily_job_limit,
    'active_child_jobs', v_active, 'max_concurrent_jobs', v_cfg.max_concurrent_jobs);
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112211_FUNCTION_CHANGED: d10_synonym_dispatch_v1'; END IF;
INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('function:d10_synonym_dispatch_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_synonym_dispatch_v1(p_exclude_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg public.synonym_pipeline_config%rowtype;
  v_job uuid;
  v_user text;
  v_target record;
  v_card record;
  v_item uuid;
  v_items integer := 0;
  v_targets integer := 0;
  v_ready integer := 0;
  v_not integer := 0;
  v_pos integer := 0;
  v_unready integer;
  v_today integer;
  v_in_job integer := 0;
  v_jobs jsonb := '[]'::jsonb;
  v_known integer;
  v_in_catalog boolean := true;
  v_new_expr integer := 0;
  v_resolution text;
  v_force boolean := false;
  v_active integer := 0;
  v_accepted constant text[] := ARRAY['multi_source','usage_verified','authoritative','verified',
    'source_verified','multi_source_verified'];
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  IF NOT v_cfg.pipeline_enabled THEN RETURN jsonb_build_object('ok', true, 'dispatched', false, 'reason', 'pipeline_disabled'); END IF;
  PERFORM pg_advisory_xact_lock(20261027, 2);

  -- agreed 27.10.2026: no wait for another active child job. A target that
  -- already waits in an active child job is joined to it (no second item for
  -- the same word). dispatcher_batch_size targets per child job; the daily
  -- limit is checked before each new child job.
  SELECT count(*) INTO v_today FROM public.lexeme_processing_jobs j
  WHERE j.input_type = 'synonym_candidate' AND j.created_at > now() - interval '24 hours';
  -- D10_synonym_concurrency_v1 (02.11.2026, agreed): max_concurrent_jobs is applied. Child jobs still running
  -- (not finished, not the job that is just ending, started in the last 6 h so a lost job cannot block forever)
  -- count; a new child job is opened only while fewer than max_concurrent_jobs run. Targets that do not fit stay
  -- 'pending' and are dispatched by a later call (maintenance tick, end of a child job).
  -- D10_synonym_active_by_stage_v1 (12.11.2026): "still running" = the supervisor has not finished the job. The item
  -- recalculation sets status 'done' and finished_at as soon as all items are done, while the supervisor still runs
  -- the enrichment chains - such a job was not counted and a second child job was opened (804908df + d5f060c0).
  SELECT count(*) INTO v_active FROM public.lexeme_processing_jobs j
  LEFT JOIN public.pipeline_supervisor_state s ON s.job_id = j.id
  WHERE j.input_type = 'synonym_candidate'
    AND coalesce(j.status, '') NOT IN ('completed', 'needs_manual_review', 'failed', 'cancelled')
    AND coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
    AND j.id IS DISTINCT FROM p_exclude_job_id AND j.created_at > now() - interval '6 hours';

  FOR v_target IN
    SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind, min(c.created_at) AS first_at
    FROM public.synonym_candidate_queue c
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
    GROUP BY 1, 2
    ORDER BY 3, 1
  LOOP
    -- the same target already waits in an active child job: join it
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job',
      child_job_id = o.child_job_id, dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      verification_evidence = CASE WHEN c.verification_evidence ? 'force_dispatch_job'
        THEN (c.verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', o.child_job_id)
        ELSE c.verification_evidence END
    FROM (SELECT c2.child_job_id FROM public.synonym_candidate_queue c2
          JOIN public.lexeme_processing_jobs j2 ON j2.id = c2.child_job_id
          LEFT JOIN public.pipeline_supervisor_state s2 ON s2.job_id = j2.id
          WHERE c2.dispatch_status = 'in_child_job' AND lower(btrim(c2.target_text)) = v_target.norm
            AND c2.child_job_id IS DISTINCT FROM p_exclude_job_id  -- the job that is just ending
            AND c2.target_kind = v_target.kind
            AND (s2.stage IS NULL OR s2.stage NOT IN ('done','needs_manual_review'))
          ORDER BY c2.dispatched_at LIMIT 1) o
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind;
    IF FOUND THEN CONTINUE; END IF;

    -- D10_synonym_force_dispatch_v1: a target sent again by a text analysis is processed even when it is ready
    v_force := EXISTS (SELECT 1 FROM public.synonym_candidate_queue c
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
        AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind
        AND c.verification_evidence ? 'force_dispatch_job');

    IF v_target.kind = 'expression' THEN
      SELECT x.id, x.normalized_key, x.verification_status INTO v_card
      FROM public.expression_catalog x WHERE x.normalized_key = v_target.norm
      ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
      v_in_catalog := FOUND;
      IF NOT v_in_catalog THEN
        -- D10 29.10.2026 (agreed, variant A): an expression that is not in the
        -- catalog first goes to the expression resolver (synonym-verifier):
        -- Ordbøkene phrase search -> its own article -> the head word article
        -- (referers) -> the expressions of that article are extracted by the
        -- existing ordbokene chain -> the expression comes back here as a
        -- catalog entry. Not found in Ordbøkene -> NAOB explanation.
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status)
        VALUES (v_target.norm, 'queued')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved')
        RETURNING r.status INTO v_resolution;
        IF v_resolution IS NULL THEN
          SELECT r.status INTO v_resolution FROM public.synonym_expression_resolution_v1 r WHERE r.norm_text = v_target.norm;
        END IF;
        IF v_resolution = 'explanation' THEN
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'not_dispatchable', stage1_status = 'rejected',
            verification_evidence = verification_evidence || jsonb_build_object('stage_a',
              jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver')),
            updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        ELSE
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        END IF;
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      ELSIF coalesce(v_card.verification_status, '') = ANY (v_accepted) AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'expression'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
    ELSE
      -- a word: main cards with a known part of speech; ready when none of
      -- them needs work (active + accepted verification)
      SELECT count(*) FILTER (WHERE NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted))),
             count(*)
        INTO v_unready, v_known
      FROM public.lexemes l
      WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.homograph_key, '') = ''
        AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
      IF v_known > 0 AND v_unready = 0 AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'lexeme'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
      IF v_known = 0 THEN
        -- D10 29.10.2026 (agreed): a word that has no card yet first goes to the
        -- resolver, which reads its Ordbøkene articles: one item per part of
        -- speech found (was: one item without part of speech -> the gate stopped
        -- it with unknown_pos_requires_review: feste, overstå, rangle).
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status, kind)
        VALUES (v_target.norm, 'queued', 'word')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', kind = 'word', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved');
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
          stage1_status = 'awaiting_target_resolution', updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      END IF;
    END IF;

    -- a full child job is closed; the next target opens a new one
    IF v_job IS NOT NULL AND v_in_job >= v_cfg.dispatcher_batch_size THEN
      PERFORM public.d10_synonym_close_child_job_v1(v_job);
      v_jobs := v_jobs || to_jsonb(v_job);
      v_job := NULL;
      v_in_job := 0;
    END IF;
    -- the child job is created with the first target that needs work
    IF v_job IS NULL THEN
      EXIT WHEN v_today >= v_cfg.daily_job_limit;
      EXIT WHEN v_active >= v_cfg.max_concurrent_jobs;
      v_today := v_today + 1;
      v_active := v_active + 1;
      SELECT j.user_id INTO v_user FROM public.synonym_candidate_queue c
      JOIN public.lexeme_processing_jobs j ON j.id = c.source_job_id
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND lower(btrim(c.target_text)) = v_target.norm
      ORDER BY c.created_at LIMIT 1;
      INSERT INTO public.lexeme_processing_jobs (user_id, input_type, input_text, status,
        total_items, done_items, partial_items, failed_items, skipped_items, summary, created_at, updated_at)
      VALUES (v_user, 'synonym_candidate', '', 'pending', 0, 0, 0, 0, 0,
        jsonb_build_object('created_by', 'd10_synonym_dispatch_v1', 'origin_type', 'synonym_candidate',
          'origin_depth', 1, 'pipeline_version', v_cfg.pipeline_version,
          'ingestion_version', 'd10_synonym_child_job_v1'), now(), now())
      RETURNING id INTO v_job;
    END IF;

    IF v_target.kind = 'expression' THEN
      INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
        normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
      VALUES (v_job, CASE WHEN v_in_catalog THEN v_card.id END, NULL, v_target.norm, v_target.norm,
        CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END, v_target.norm,
        'expression', 'expression', 'pending', 'source_checks', 0, 3,
        jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
          'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
          'expression_in_catalog', v_in_catalog))
      RETURNING id INTO v_item;
      INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
        query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
      SELECT v_job, v_item, NULL, s, 'lemma', CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END,
        v_target.norm, 'expression', 'pending', 0, 3,
        '{}'::jsonb, '[]'::jsonb, 1
      FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
      v_items := v_items + 1; v_pos := v_pos + 1;
    ELSE
      -- like analyze-text for a single word: one item per known part of
      -- speech that still needs work (not the first homonym!), or one item
      -- without part of speech for a word that is not in the database yet
      IF v_known > 0 THEN
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (v_force OR NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted)))
          ORDER BY l.pos, l.id
        LOOP
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, lower(btrim(v_card.lemma)), v_target.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
              'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT v_job, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), v_target.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
      ELSE
        INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
          normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
        VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, v_target.norm, v_target.norm,
          NULL, 'token', 'pending', 'source_checks', 0, 3,
          jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
            'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1))
        RETURNING id INTO v_item;
        INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
          query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
        SELECT v_job, v_item, NULL, s, 'lemma', v_target.norm, v_target.norm, 'token', 'pending', 0, 3,
          '{}'::jsonb, '[]'::jsonb, 1
        FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
        v_items := v_items + 1;
      END IF;
      v_pos := v_pos + 1;
    END IF;

    UPDATE public.synonym_candidate_queue SET dispatch_status = 'in_child_job', child_job_id = v_job,
      dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      -- D10_synonym_force_dispatch_v1: the force mark is used once
      verification_evidence = CASE WHEN verification_evidence ? 'force_dispatch_job'
        THEN (verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', v_job)
        ELSE verification_evidence END
    WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
      AND lower(btrim(target_text)) = v_target.norm AND target_kind = v_target.kind;
    v_targets := v_targets + 1;
    v_in_job := v_in_job + 1;
  END LOOP;

  IF v_job IS NOT NULL THEN
    PERFORM public.d10_synonym_close_child_job_v1(v_job);
    v_jobs := v_jobs || to_jsonb(v_job);
  END IF;
  RETURN jsonb_build_object('ok', true, 'dispatched', jsonb_array_length(v_jobs) > 0, 'child_job_ids', v_jobs,
    'targets', v_targets, 'items', v_items, 'skipped_ready', v_ready, 'not_dispatchable', v_not, 'new_expressions', v_new_expr,
    'daily_limit_reached', v_today >= v_cfg.daily_job_limit,
    'active_child_jobs', v_active, 'max_concurrent_jobs', v_cfg.max_concurrent_jobs);
END
$function$
$new$; END $guard$;

DO $guard$ DECLARE d text; oid_now oid; BEGIN
SELECT p.oid INTO STRICT oid_now FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='d10_synonym_rerun_v1';
d:=replace(pg_get_functiondef(oid_now),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_synonym_rerun_v1(p_candidate_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_reset integer;
  v_dispatch jsonb;
BEGIN
  IF coalesce(cardinality(p_candidate_ids), 0) = 0 THEN
    RETURN jsonb_build_object('ok', true, 'reset', 0);
  END IF;
  IF cardinality(p_candidate_ids) > 1000 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'TOO_MANY_CANDIDATES');
  END IF;
  UPDATE public.synonym_candidate_queue c
  SET dispatch_status = 'pending', stage1_status = 'candidate', child_job_id = NULL,
      target_entity_ids = '[]'::jsonb, updated_at = now(),
      verification_evidence = (coalesce(c.verification_evidence,'{}'::jsonb)-'stage2_job'-'stage2_unfinished'-'stage2_unfinished_at'-'stage2_unfinished_reason') || jsonb_build_object('rerun',
        jsonb_build_object('at', now(), 'was', c.dispatch_status, 'child_job_id', c.child_job_id))
  WHERE c.id = ANY (p_candidate_ids) AND c.origin_depth = 0
    AND (c.dispatch_status = 'not_dispatchable'
      OR (c.dispatch_status IN ('enrichment_done', 'skipped_ready') AND c.target_entity_ids = '[]'::jsonb));
  GET DIAGNOSTICS v_reset = ROW_COUNT;
  IF v_reset = 0 THEN
    RETURN jsonb_build_object('ok', true, 'reset', 0);
  END IF;
  v_dispatch := public.d10_synonym_dispatch_v1(NULL);
  RETURN jsonb_build_object('ok', true, 'reset', v_reset, 'dispatch', v_dispatch);
END
$function$
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_synonym_rerun_v1(p_candidate_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_reset integer;
  v_dispatch jsonb;
BEGIN
  IF coalesce(cardinality(p_candidate_ids), 0) = 0 THEN
    RETURN jsonb_build_object('ok', true, 'reset', 0);
  END IF;
  IF cardinality(p_candidate_ids) > 1000 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'TOO_MANY_CANDIDATES');
  END IF;
  UPDATE public.synonym_candidate_queue c
  SET dispatch_status = 'pending', stage1_status = 'candidate', child_job_id = NULL,
      target_entity_ids = '[]'::jsonb, updated_at = now(),
      verification_evidence = c.verification_evidence || jsonb_build_object('rerun',
        jsonb_build_object('at', now(), 'was', c.dispatch_status, 'child_job_id', c.child_job_id))
  WHERE c.id = ANY (p_candidate_ids) AND c.origin_depth = 0
    AND (c.dispatch_status = 'not_dispatchable'
      OR (c.dispatch_status IN ('enrichment_done', 'skipped_ready') AND c.target_entity_ids = '[]'::jsonb));
  GET DIAGNOSTICS v_reset = ROW_COUNT;
  IF v_reset = 0 THEN
    RETURN jsonb_build_object('ok', true, 'reset', 0);
  END IF;
  v_dispatch := public.d10_synonym_dispatch_v1(NULL);
  RETURN jsonb_build_object('ok', true, 'reset', v_reset, 'dispatch', v_dispatch);
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112211_FUNCTION_CHANGED: d10_synonym_rerun_v1'; END IF;
INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('function:d10_synonym_rerun_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_synonym_rerun_v1(p_candidate_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_reset integer;
  v_dispatch jsonb;
BEGIN
  IF coalesce(cardinality(p_candidate_ids), 0) = 0 THEN
    RETURN jsonb_build_object('ok', true, 'reset', 0);
  END IF;
  IF cardinality(p_candidate_ids) > 1000 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'TOO_MANY_CANDIDATES');
  END IF;
  UPDATE public.synonym_candidate_queue c
  SET dispatch_status = 'pending', stage1_status = 'candidate', child_job_id = NULL,
      target_entity_ids = '[]'::jsonb, updated_at = now(),
      verification_evidence = (coalesce(c.verification_evidence,'{}'::jsonb)-'stage2_job'-'stage2_unfinished'-'stage2_unfinished_at'-'stage2_unfinished_reason') || jsonb_build_object('rerun',
        jsonb_build_object('at', now(), 'was', c.dispatch_status, 'child_job_id', c.child_job_id))
  WHERE c.id = ANY (p_candidate_ids) AND c.origin_depth = 0
    AND (c.dispatch_status = 'not_dispatchable'
      OR (c.dispatch_status IN ('enrichment_done', 'skipped_ready') AND c.target_entity_ids = '[]'::jsonb));
  GET DIAGNOSTICS v_reset = ROW_COUNT;
  IF v_reset = 0 THEN
    RETURN jsonb_build_object('ok', true, 'reset', 0);
  END IF;
  v_dispatch := public.d10_synonym_dispatch_v1(NULL);
  RETURN jsonb_build_object('ok', true, 'reset', v_reset, 'dispatch', v_dispatch);
END
$function$
$new$; END $guard$;

DO $guard$ DECLARE d text; oid_now oid; BEGIN
SELECT p.oid INTO STRICT oid_now FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='d10_job_stage2_add_item_v1';
d:=replace(pg_get_functiondef(oid_now),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_job_stage2_add_item_v1(p_job_id uuid, p_norm text, p_kind text, p_expression_id uuid, p_lexeme_id uuid, p_pos text, p_origin text, OUT o_item_id uuid, OUT o_added boolean)
 RETURNS record
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-07: one item of stage 2 (the same shape as the synonym child jobs made); an item that is already in the job
-- is reused (o_added = false)
DECLARE
  v_key text;
  v_lemma text;
BEGIN
  o_added := false;
  IF EXISTS(SELECT 1 FROM public.lexeme_processing_jobs j WHERE j.id=p_job_id
    AND (j.summary ? 'stage2_synonyms_at' OR j.summary->>'stage2_synonym_membership_closed'='true')) THEN
    SELECT i.id INTO o_item_id FROM public.lexeme_processing_items i WHERE i.job_id=p_job_id
      AND ((p_kind='expression' AND i.expression_id=p_expression_id)
        OR (p_kind<>'expression' AND i.lexeme_id=p_lexeme_id AND p_lexeme_id IS NOT NULL)) LIMIT 1;
    RETURN;
  END IF;
  IF p_kind = 'expression' THEN
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id AND o.expression_id = p_expression_id LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    SELECT x.normalized_key INTO v_key FROM public.expression_catalog x WHERE x.id = p_expression_id;
    v_key := coalesce(v_key, p_norm);
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, p_expression_id, NULL, p_norm, p_norm, v_key, p_norm, 'expression', 'expression', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'expression_in_catalog', true,
        'stage2_origin', p_origin))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, NULL, s, 'lemma', v_key, p_norm, 'expression', 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  ELSIF p_lexeme_id IS NOT NULL THEN
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id
      AND (o.lexeme_id = p_lexeme_id OR o.result_summary->>'resolved_lexeme_id' = p_lexeme_id::text) LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    SELECT l.lemma INTO v_lemma FROM public.lexemes l WHERE l.id = p_lexeme_id;
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, NULL, NULL, p_norm, p_norm, lower(btrim(v_lemma)), p_norm, p_pos, 'token', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'stage2_origin', p_origin,
        'resolved_lexeme_id', p_lexeme_id, 'resolved_lemma', v_lemma, 'resolved_pos', p_pos))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, p_lexeme_id, s, 'lemma', lower(btrim(v_lemma)), p_norm, 'token', 'pending', 0, 3,
      '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  ELSE
    -- a word without a card: one item WITH a part of speech (from the source or from its Ordbøkene articles)
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id AND o.match_type = 'token' AND lower(btrim(o.normalized_lemma)) = p_norm
      AND o.pos IS NOT DISTINCT FROM p_pos LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, NULL, NULL, p_norm, p_norm, p_norm, p_norm, p_pos, 'token', 'pending', 'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'stage2_origin', p_origin,
        'pos_basis', CASE WHEN p_origin = 'head_word' THEN 'expression_article' ELSE 'source_or_ordbokene' END))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, NULL, s, 'lemma', p_norm, p_norm, 'token', 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  END IF;
  INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
  VALUES (o_item_id, p_job_id, CASE WHEN p_origin = 'head_word' THEN 'head_word' ELSE 'synonym' END, p_norm, p_kind)
  ON CONFLICT (item_id) DO NOTHING;
  o_added := true;
END
$function$
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_job_stage2_add_item_v1(p_job_id uuid, p_norm text, p_kind text, p_expression_id uuid, p_lexeme_id uuid, p_pos text, p_origin text, OUT o_item_id uuid, OUT o_added boolean)
 RETURNS record
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-07: one item of stage 2 (the same shape as the synonym child jobs made); an item that is already in the job
-- is reused (o_added = false)
DECLARE
  v_key text;
  v_lemma text;
BEGIN
  o_added := false;
  IF p_kind = 'expression' THEN
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id AND o.expression_id = p_expression_id LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    SELECT x.normalized_key INTO v_key FROM public.expression_catalog x WHERE x.id = p_expression_id;
    v_key := coalesce(v_key, p_norm);
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, p_expression_id, NULL, p_norm, p_norm, v_key, p_norm, 'expression', 'expression', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'expression_in_catalog', true,
        'stage2_origin', p_origin))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, NULL, s, 'lemma', v_key, p_norm, 'expression', 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  ELSIF p_lexeme_id IS NOT NULL THEN
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id
      AND (o.lexeme_id = p_lexeme_id OR o.result_summary->>'resolved_lexeme_id' = p_lexeme_id::text) LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    SELECT l.lemma INTO v_lemma FROM public.lexemes l WHERE l.id = p_lexeme_id;
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, NULL, NULL, p_norm, p_norm, lower(btrim(v_lemma)), p_norm, p_pos, 'token', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'stage2_origin', p_origin,
        'resolved_lexeme_id', p_lexeme_id, 'resolved_lemma', v_lemma, 'resolved_pos', p_pos))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, p_lexeme_id, s, 'lemma', lower(btrim(v_lemma)), p_norm, 'token', 'pending', 0, 3,
      '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  ELSE
    -- a word without a card: one item WITH a part of speech (from the source or from its Ordbøkene articles)
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id AND o.match_type = 'token' AND lower(btrim(o.normalized_lemma)) = p_norm
      AND o.pos IS NOT DISTINCT FROM p_pos LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, NULL, NULL, p_norm, p_norm, p_norm, p_norm, p_pos, 'token', 'pending', 'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'stage2_origin', p_origin,
        'pos_basis', CASE WHEN p_origin = 'head_word' THEN 'expression_article' ELSE 'source_or_ordbokene' END))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, NULL, s, 'lemma', p_norm, p_norm, 'token', 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  END IF;
  INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
  VALUES (o_item_id, p_job_id, CASE WHEN p_origin = 'head_word' THEN 'head_word' ELSE 'synonym' END, p_norm, p_kind)
  ON CONFLICT (item_id) DO NOTHING;
  o_added := true;
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112211_FUNCTION_CHANGED: d10_job_stage2_add_item_v1'; END IF;
INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('function:d10_job_stage2_add_item_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_job_stage2_add_item_v1(p_job_id uuid, p_norm text, p_kind text, p_expression_id uuid, p_lexeme_id uuid, p_pos text, p_origin text, OUT o_item_id uuid, OUT o_added boolean)
 RETURNS record
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-07: one item of stage 2 (the same shape as the synonym child jobs made); an item that is already in the job
-- is reused (o_added = false)
DECLARE
  v_key text;
  v_lemma text;
BEGIN
  o_added := false;
  IF EXISTS(SELECT 1 FROM public.lexeme_processing_jobs j WHERE j.id=p_job_id
    AND (j.summary ? 'stage2_synonyms_at' OR j.summary->>'stage2_synonym_membership_closed'='true')) THEN
    SELECT i.id INTO o_item_id FROM public.lexeme_processing_items i WHERE i.job_id=p_job_id
      AND ((p_kind='expression' AND i.expression_id=p_expression_id)
        OR (p_kind<>'expression' AND i.lexeme_id=p_lexeme_id AND p_lexeme_id IS NOT NULL)) LIMIT 1;
    RETURN;
  END IF;
  IF p_kind = 'expression' THEN
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id AND o.expression_id = p_expression_id LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    SELECT x.normalized_key INTO v_key FROM public.expression_catalog x WHERE x.id = p_expression_id;
    v_key := coalesce(v_key, p_norm);
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, p_expression_id, NULL, p_norm, p_norm, v_key, p_norm, 'expression', 'expression', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'expression_in_catalog', true,
        'stage2_origin', p_origin))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, NULL, s, 'lemma', v_key, p_norm, 'expression', 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  ELSIF p_lexeme_id IS NOT NULL THEN
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id
      AND (o.lexeme_id = p_lexeme_id OR o.result_summary->>'resolved_lexeme_id' = p_lexeme_id::text) LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    SELECT l.lemma INTO v_lemma FROM public.lexemes l WHERE l.id = p_lexeme_id;
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, NULL, NULL, p_norm, p_norm, lower(btrim(v_lemma)), p_norm, p_pos, 'token', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'stage2_origin', p_origin,
        'resolved_lexeme_id', p_lexeme_id, 'resolved_lemma', v_lemma, 'resolved_pos', p_pos))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, p_lexeme_id, s, 'lemma', lower(btrim(v_lemma)), p_norm, 'token', 'pending', 0, 3,
      '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  ELSE
    -- a word without a card: one item WITH a part of speech (from the source or from its Ordbøkene articles)
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id AND o.match_type = 'token' AND lower(btrim(o.normalized_lemma)) = p_norm
      AND o.pos IS NOT DISTINCT FROM p_pos LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, NULL, NULL, p_norm, p_norm, p_norm, p_norm, p_pos, 'token', 'pending', 'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'stage2_origin', p_origin,
        'pos_basis', CASE WHEN p_origin = 'head_word' THEN 'expression_article' ELSE 'source_or_ordbokene' END))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, NULL, s, 'lemma', p_norm, p_norm, 'token', 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  END IF;
  INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
  VALUES (o_item_id, p_job_id, CASE WHEN p_origin = 'head_word' THEN 'head_word' ELSE 'synonym' END, p_norm, p_kind)
  ON CONFLICT (item_id) DO NOTHING;
  o_added := true;
END
$function$
$new$; END $guard$;

DO $guard$ DECLARE d text; oid_now oid; BEGIN
SELECT p.oid INTO STRICT oid_now FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='d10_synonym_after_job_v1';
d:=replace(pg_get_functiondef(oid_now),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_synonym_after_job_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_job public.lexeme_processing_jobs%rowtype;
  v_collected integer := 0;
  v_done integer := 0;
  v_deferred integer := 0;
  v_cleared integer := 0;
  v_in_job integer := 0;
  v_dispatch jsonb := '{}'::jsonb;
  v_pairs jsonb := '{}'::jsonb;
  v_bm jsonb := '{}'::jsonb;
BEGIN
  SELECT * INTO v_job FROM public.lexeme_processing_jobs WHERE id = p_job_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;

  -- C-1114-05: a two-stage job collected its synonyms at the start of stage 2 (d10_job_stage2_synonyms_v1)
  IF coalesce(v_job.summary, '{}'::jsonb) ? 'stage2_synonyms_at' THEN
    v_bm := jsonb_build_object('ok', true, 'skipped', 'collected_at_stage2');
  ELSE
  v_collected := public.d10_synonym_collect_job_v1(p_job_id);
  -- D10 30.10.2026 (agreed): synonyms of ordinary words from Bokmålsordboka
  -- (gloss items that are a list of words); never breaks the job
  BEGIN
    v_bm := public.d10_synonym_bm_collect_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_bm := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;
  END IF;

  IF v_job.input_type = 'synonym_candidate' THEN
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'enrichment_done',
      enrichment_done_at = now(),
      target_entity_ids = public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)), c.target_kind),
      updated_at = now()
    WHERE c.child_job_id = p_job_id AND c.dispatch_status = 'in_child_job';
    GET DIAGNOSTICS v_done = ROW_COUNT;
    -- cards CREATED by this child job: no family 360, no own synonyms yet
    INSERT INTO private.d10_deferred_enrichment_v1 (lexeme_id, facets, reason, job_id)
    SELECT DISTINCT i.lexeme_id, ARRAY['family_360'], 'synonym_child_job', p_job_id
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL AND l.created_at >= v_job.created_at
    ON CONFLICT (lexeme_id) DO NOTHING;
    GET DIAGNOSTICS v_deferred = ROW_COUNT;
  ELSE
    -- a normal job processes everything (family 360 included)
    DELETE FROM private.d10_deferred_enrichment_v1 d
    USING public.lexeme_processing_items i
    WHERE i.job_id = p_job_id AND i.lexeme_id = d.lexeme_id
      -- C-1114-05: only the stage-1 words got their family 360 in this job
      AND NOT public.d10_item_stage2_v1(i.id)
      AND v_job.status='completed'
      AND EXISTS(SELECT 1 FROM private.synonym_family_completed_v1 f WHERE f.job_id=p_job_id)
      AND NOT EXISTS(SELECT 1 FROM public.pipeline_supervisor_state s WHERE s.job_id=p_job_id
        AND coalesce(s.enrichment_offsets->>'__d10_family_injection_skipped_v1__','0')='1')
      AND EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE e.job_id=p_job_id AND e.item_id=i.id AND e.chain='ordbokene' AND e.status IN ('done','no_data'))
      AND NOT EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE e.job_id=p_job_id AND e.status NOT IN ('done','no_data'));
    GET DIAGNOSTICS v_cleared = ROW_COUNT;
    -- C-1114-05: synonym targets processed in stage 2 of THIS job record their cards, as after a child job
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'enrichment_done',
      enrichment_done_at = now(),
      target_entity_ids = public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)), c.target_kind),
      updated_at = now()
    WHERE c.child_job_id = p_job_id AND c.dispatch_status = 'in_child_job';
    GET DIAGNOSTICS v_in_job = ROW_COUNT;
    -- cards CREATED by the stage-2 synonym items: no family 360, no own synonyms yet (as in a child job)
    INSERT INTO private.d10_deferred_enrichment_v1 (lexeme_id, facets, reason, job_id)
    SELECT DISTINCT i.lexeme_id, ARRAY['family_360'], 'synonym_stage2', p_job_id
    FROM private.d10_job_stage2_items_v1 s
    JOIN public.lexeme_processing_items i ON i.id = s.item_id
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE s.job_id = p_job_id AND i.lexeme_id IS NOT NULL AND l.created_at >= v_job.created_at
      AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items o
        WHERE o.job_id = p_job_id AND o.lexeme_id = i.lexeme_id AND NOT public.d10_item_stage2_v1(o.id))
    ON CONFLICT (lexeme_id) DO NOTHING;
  END IF;

  -- D10_synonym_force_dispatch_v1 (02.11.2026, agreed): a text analysis ALWAYS sends the target cards of its
  -- candidates to a child job again (fresh translations and data), even when they are ready. Only the candidates
  -- this job collected (source_job_id), active, depth 0, already enriched or skipped as ready. Child jobs
  -- (input_type synonym_candidate) never force, so there is no chain. Waiting pairs of these candidates are
  -- superseded, parked ones included (no AI on data that is about to change); new pairs are prepared after the
  -- child job.
  IF coalesce(v_job.input_type, '') <> 'synonym_candidate'
    AND NOT (coalesce(v_job.summary,'{}'::jsonb) ? 'stage2_synonyms_at')
    AND coalesce(v_job.summary->>'stage2_synonym_membership_closed','false') <> 'true' THEN
    -- D10_synonym_budget_v1: candidates of a text analysis are marked; their pairs do not count in the daily AI
    -- limit for 24 h (the whole-base walk does not go through here and stays limited)
    UPDATE public.synonym_candidate_queue c SET verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
        || jsonb_build_object('analysis_job', p_job_id, 'analysis_at', now()), updated_at = now()
    WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0;
    WITH f AS (
      UPDATE public.synonym_candidate_queue c SET dispatch_status = 'pending', stage1_status = 'candidate',
        verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
          || jsonb_build_object('force_dispatch_job', p_job_id, 'force_dispatch_at', now(),
               'force_dispatch_from', c.dispatch_status),
        updated_at = now()
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND c.dispatch_status IN ('enrichment_done', 'skipped_ready')
        -- C-1114-05: targets just processed in stage 2 of this job are fresh: not sent to a child job again
        AND c.child_job_id IS DISTINCT FROM p_job_id
      RETURNING c.id
    )
    UPDATE public.synonym_pair_v1 p SET status = 'superseded', rule_reason = 'force_dispatch', lease_token = NULL,
      lease_until = NULL, updated_at = now()
    FROM f WHERE p.candidate_id = f.id AND p.status IN ('queued', 'retry_wait');
  END IF;

  v_dispatch := public.d10_synonym_dispatch_v1(p_job_id);

  -- D10 28.10.2026 (stage A): pairs for verification; never breaks the job
  BEGIN
    v_pairs := public.d10_synonym_prepare_for_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_pairs := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;

  IF v_bm->>'ok'='false' THEN
    PERFORM public.d10_synonym_job_error_v1(p_job_id,v_bm->>'error');
  ELSE
    UPDATE private.synonym_job_retry_v1 SET status='done',last_error=NULL,updated_at=now() WHERE job_id=p_job_id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'collected', v_collected, 'enrichment_done', v_done,
    'deferred_marked', v_deferred, 'deferred_cleared', v_cleared, 'in_job_done', v_in_job, 'dispatch', v_dispatch, 'pairs', v_pairs,
    'bm', v_bm);
EXCEPTION WHEN OTHERS THEN
  PERFORM public.d10_synonym_job_error_v1(p_job_id,SQLSTATE || ':' || SQLERRM);
  RETURN jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
END
$function$
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_synonym_after_job_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_job public.lexeme_processing_jobs%rowtype;
  v_collected integer := 0;
  v_done integer := 0;
  v_deferred integer := 0;
  v_cleared integer := 0;
  v_in_job integer := 0;
  v_dispatch jsonb := '{}'::jsonb;
  v_pairs jsonb := '{}'::jsonb;
  v_bm jsonb := '{}'::jsonb;
BEGIN
  SELECT * INTO v_job FROM public.lexeme_processing_jobs WHERE id = p_job_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;

  -- C-1114-05: a two-stage job collected its synonyms at the start of stage 2 (d10_job_stage2_synonyms_v1)
  IF coalesce(v_job.summary, '{}'::jsonb) ? 'stage2_synonyms_at' THEN
    v_bm := jsonb_build_object('ok', true, 'skipped', 'collected_at_stage2');
  ELSE
  v_collected := public.d10_synonym_collect_job_v1(p_job_id);
  -- D10 30.10.2026 (agreed): synonyms of ordinary words from Bokmålsordboka
  -- (gloss items that are a list of words); never breaks the job
  BEGIN
    v_bm := public.d10_synonym_bm_collect_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_bm := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;
  END IF;

  IF v_job.input_type = 'synonym_candidate' THEN
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'enrichment_done',
      enrichment_done_at = now(),
      target_entity_ids = public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)), c.target_kind),
      updated_at = now()
    WHERE c.child_job_id = p_job_id AND c.dispatch_status = 'in_child_job';
    GET DIAGNOSTICS v_done = ROW_COUNT;
    -- cards CREATED by this child job: no family 360, no own synonyms yet
    INSERT INTO private.d10_deferred_enrichment_v1 (lexeme_id, facets, reason, job_id)
    SELECT DISTINCT i.lexeme_id, ARRAY['family_360'], 'synonym_child_job', p_job_id
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL AND l.created_at >= v_job.created_at
    ON CONFLICT (lexeme_id) DO NOTHING;
    GET DIAGNOSTICS v_deferred = ROW_COUNT;
  ELSE
    -- a normal job processes everything (family 360 included)
    DELETE FROM private.d10_deferred_enrichment_v1 d
    USING public.lexeme_processing_items i
    WHERE i.job_id = p_job_id AND i.lexeme_id = d.lexeme_id
      -- C-1114-05: only the stage-1 words got their family 360 in this job
      AND NOT public.d10_item_stage2_v1(i.id)
      AND v_job.status='completed'
      AND EXISTS(SELECT 1 FROM private.synonym_family_completed_v1 f WHERE f.job_id=p_job_id)
      AND NOT EXISTS(SELECT 1 FROM public.pipeline_supervisor_state s WHERE s.job_id=p_job_id
        AND coalesce(s.enrichment_offsets->>'__d10_family_injection_skipped_v1__','0')='1')
      AND EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE e.job_id=p_job_id AND e.item_id=i.id AND e.chain='ordbokene' AND e.status IN ('done','no_data'))
      AND NOT EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE e.job_id=p_job_id AND e.status NOT IN ('done','no_data'));
    GET DIAGNOSTICS v_cleared = ROW_COUNT;
    -- C-1114-05: synonym targets processed in stage 2 of THIS job record their cards, as after a child job
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'enrichment_done',
      enrichment_done_at = now(),
      target_entity_ids = public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)), c.target_kind),
      updated_at = now()
    WHERE c.child_job_id = p_job_id AND c.dispatch_status = 'in_child_job';
    GET DIAGNOSTICS v_in_job = ROW_COUNT;
    -- cards CREATED by the stage-2 synonym items: no family 360, no own synonyms yet (as in a child job)
    INSERT INTO private.d10_deferred_enrichment_v1 (lexeme_id, facets, reason, job_id)
    SELECT DISTINCT i.lexeme_id, ARRAY['family_360'], 'synonym_stage2', p_job_id
    FROM private.d10_job_stage2_items_v1 s
    JOIN public.lexeme_processing_items i ON i.id = s.item_id
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE s.job_id = p_job_id AND i.lexeme_id IS NOT NULL AND l.created_at >= v_job.created_at
      AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items o
        WHERE o.job_id = p_job_id AND o.lexeme_id = i.lexeme_id AND NOT public.d10_item_stage2_v1(o.id))
    ON CONFLICT (lexeme_id) DO NOTHING;
  END IF;

  -- D10_synonym_force_dispatch_v1 (02.11.2026, agreed): a text analysis ALWAYS sends the target cards of its
  -- candidates to a child job again (fresh translations and data), even when they are ready. Only the candidates
  -- this job collected (source_job_id), active, depth 0, already enriched or skipped as ready. Child jobs
  -- (input_type synonym_candidate) never force, so there is no chain. Waiting pairs of these candidates are
  -- superseded, parked ones included (no AI on data that is about to change); new pairs are prepared after the
  -- child job.
  IF coalesce(v_job.input_type, '') <> 'synonym_candidate' THEN
    -- D10_synonym_budget_v1: candidates of a text analysis are marked; their pairs do not count in the daily AI
    -- limit for 24 h (the whole-base walk does not go through here and stays limited)
    UPDATE public.synonym_candidate_queue c SET verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
        || jsonb_build_object('analysis_job', p_job_id, 'analysis_at', now()), updated_at = now()
    WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0;
    WITH f AS (
      UPDATE public.synonym_candidate_queue c SET dispatch_status = 'pending', stage1_status = 'candidate',
        verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
          || jsonb_build_object('force_dispatch_job', p_job_id, 'force_dispatch_at', now(),
               'force_dispatch_from', c.dispatch_status),
        updated_at = now()
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND c.dispatch_status IN ('enrichment_done', 'skipped_ready')
        -- C-1114-05: targets just processed in stage 2 of this job are fresh: not sent to a child job again
        AND c.child_job_id IS DISTINCT FROM p_job_id
      RETURNING c.id
    )
    UPDATE public.synonym_pair_v1 p SET status = 'superseded', rule_reason = 'force_dispatch', lease_token = NULL,
      lease_until = NULL, updated_at = now()
    FROM f WHERE p.candidate_id = f.id AND p.status IN ('queued', 'retry_wait');
  END IF;

  v_dispatch := public.d10_synonym_dispatch_v1(p_job_id);

  -- D10 28.10.2026 (stage A): pairs for verification; never breaks the job
  BEGIN
    v_pairs := public.d10_synonym_prepare_for_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_pairs := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;

  IF v_bm->>'ok'='false' THEN
    PERFORM public.d10_synonym_job_error_v1(p_job_id,v_bm->>'error');
  ELSE
    UPDATE private.synonym_job_retry_v1 SET status='done',last_error=NULL,updated_at=now() WHERE job_id=p_job_id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'collected', v_collected, 'enrichment_done', v_done,
    'deferred_marked', v_deferred, 'deferred_cleared', v_cleared, 'in_job_done', v_in_job, 'dispatch', v_dispatch, 'pairs', v_pairs,
    'bm', v_bm);
EXCEPTION WHEN OTHERS THEN
  PERFORM public.d10_synonym_job_error_v1(p_job_id,SQLSTATE || ':' || SQLERRM);
  RETURN jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112211_FUNCTION_CHANGED: d10_synonym_after_job_v1'; END IF;
INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('function:d10_synonym_after_job_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_synonym_after_job_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_job public.lexeme_processing_jobs%rowtype;
  v_collected integer := 0;
  v_done integer := 0;
  v_deferred integer := 0;
  v_cleared integer := 0;
  v_in_job integer := 0;
  v_dispatch jsonb := '{}'::jsonb;
  v_pairs jsonb := '{}'::jsonb;
  v_bm jsonb := '{}'::jsonb;
BEGIN
  SELECT * INTO v_job FROM public.lexeme_processing_jobs WHERE id = p_job_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;

  -- C-1114-05: a two-stage job collected its synonyms at the start of stage 2 (d10_job_stage2_synonyms_v1)
  IF coalesce(v_job.summary, '{}'::jsonb) ? 'stage2_synonyms_at' THEN
    v_bm := jsonb_build_object('ok', true, 'skipped', 'collected_at_stage2');
  ELSE
  v_collected := public.d10_synonym_collect_job_v1(p_job_id);
  -- D10 30.10.2026 (agreed): synonyms of ordinary words from Bokmålsordboka
  -- (gloss items that are a list of words); never breaks the job
  BEGIN
    v_bm := public.d10_synonym_bm_collect_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_bm := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;
  END IF;

  IF v_job.input_type = 'synonym_candidate' THEN
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'enrichment_done',
      enrichment_done_at = now(),
      target_entity_ids = public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)), c.target_kind),
      updated_at = now()
    WHERE c.child_job_id = p_job_id AND c.dispatch_status = 'in_child_job';
    GET DIAGNOSTICS v_done = ROW_COUNT;
    -- cards CREATED by this child job: no family 360, no own synonyms yet
    INSERT INTO private.d10_deferred_enrichment_v1 (lexeme_id, facets, reason, job_id)
    SELECT DISTINCT i.lexeme_id, ARRAY['family_360'], 'synonym_child_job', p_job_id
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL AND l.created_at >= v_job.created_at
    ON CONFLICT (lexeme_id) DO NOTHING;
    GET DIAGNOSTICS v_deferred = ROW_COUNT;
  ELSE
    -- a normal job processes everything (family 360 included)
    DELETE FROM private.d10_deferred_enrichment_v1 d
    USING public.lexeme_processing_items i
    WHERE i.job_id = p_job_id AND i.lexeme_id = d.lexeme_id
      -- C-1114-05: only the stage-1 words got their family 360 in this job
      AND NOT public.d10_item_stage2_v1(i.id)
      AND v_job.status='completed'
      AND EXISTS(SELECT 1 FROM private.synonym_family_completed_v1 f WHERE f.job_id=p_job_id)
      AND NOT EXISTS(SELECT 1 FROM public.pipeline_supervisor_state s WHERE s.job_id=p_job_id
        AND coalesce(s.enrichment_offsets->>'__d10_family_injection_skipped_v1__','0')='1')
      AND EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE e.job_id=p_job_id AND e.item_id=i.id AND e.chain='ordbokene' AND e.status IN ('done','no_data'))
      AND NOT EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE e.job_id=p_job_id AND e.status NOT IN ('done','no_data'));
    GET DIAGNOSTICS v_cleared = ROW_COUNT;
    -- C-1114-05: synonym targets processed in stage 2 of THIS job record their cards, as after a child job
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'enrichment_done',
      enrichment_done_at = now(),
      target_entity_ids = public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)), c.target_kind),
      updated_at = now()
    WHERE c.child_job_id = p_job_id AND c.dispatch_status = 'in_child_job';
    GET DIAGNOSTICS v_in_job = ROW_COUNT;
    -- cards CREATED by the stage-2 synonym items: no family 360, no own synonyms yet (as in a child job)
    INSERT INTO private.d10_deferred_enrichment_v1 (lexeme_id, facets, reason, job_id)
    SELECT DISTINCT i.lexeme_id, ARRAY['family_360'], 'synonym_stage2', p_job_id
    FROM private.d10_job_stage2_items_v1 s
    JOIN public.lexeme_processing_items i ON i.id = s.item_id
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE s.job_id = p_job_id AND i.lexeme_id IS NOT NULL AND l.created_at >= v_job.created_at
      AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items o
        WHERE o.job_id = p_job_id AND o.lexeme_id = i.lexeme_id AND NOT public.d10_item_stage2_v1(o.id))
    ON CONFLICT (lexeme_id) DO NOTHING;
  END IF;

  -- D10_synonym_force_dispatch_v1 (02.11.2026, agreed): a text analysis ALWAYS sends the target cards of its
  -- candidates to a child job again (fresh translations and data), even when they are ready. Only the candidates
  -- this job collected (source_job_id), active, depth 0, already enriched or skipped as ready. Child jobs
  -- (input_type synonym_candidate) never force, so there is no chain. Waiting pairs of these candidates are
  -- superseded, parked ones included (no AI on data that is about to change); new pairs are prepared after the
  -- child job.
  IF coalesce(v_job.input_type, '') <> 'synonym_candidate'
    AND NOT (coalesce(v_job.summary,'{}'::jsonb) ? 'stage2_synonyms_at')
    AND coalesce(v_job.summary->>'stage2_synonym_membership_closed','false') <> 'true' THEN
    -- D10_synonym_budget_v1: candidates of a text analysis are marked; their pairs do not count in the daily AI
    -- limit for 24 h (the whole-base walk does not go through here and stays limited)
    UPDATE public.synonym_candidate_queue c SET verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
        || jsonb_build_object('analysis_job', p_job_id, 'analysis_at', now()), updated_at = now()
    WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0;
    WITH f AS (
      UPDATE public.synonym_candidate_queue c SET dispatch_status = 'pending', stage1_status = 'candidate',
        verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
          || jsonb_build_object('force_dispatch_job', p_job_id, 'force_dispatch_at', now(),
               'force_dispatch_from', c.dispatch_status),
        updated_at = now()
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND c.dispatch_status IN ('enrichment_done', 'skipped_ready')
        -- C-1114-05: targets just processed in stage 2 of this job are fresh: not sent to a child job again
        AND c.child_job_id IS DISTINCT FROM p_job_id
      RETURNING c.id
    )
    UPDATE public.synonym_pair_v1 p SET status = 'superseded', rule_reason = 'force_dispatch', lease_token = NULL,
      lease_until = NULL, updated_at = now()
    FROM f WHERE p.candidate_id = f.id AND p.status IN ('queued', 'retry_wait');
  END IF;

  v_dispatch := public.d10_synonym_dispatch_v1(p_job_id);

  -- D10 28.10.2026 (stage A): pairs for verification; never breaks the job
  BEGIN
    v_pairs := public.d10_synonym_prepare_for_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_pairs := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;

  IF v_bm->>'ok'='false' THEN
    PERFORM public.d10_synonym_job_error_v1(p_job_id,v_bm->>'error');
  ELSE
    UPDATE private.synonym_job_retry_v1 SET status='done',last_error=NULL,updated_at=now() WHERE job_id=p_job_id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'collected', v_collected, 'enrichment_done', v_done,
    'deferred_marked', v_deferred, 'deferred_cleared', v_cleared, 'in_job_done', v_in_job, 'dispatch', v_dispatch, 'pairs', v_pairs,
    'bm', v_bm);
EXCEPTION WHEN OTHERS THEN
  PERFORM public.d10_synonym_job_error_v1(p_job_id,SQLSTATE || ':' || SQLERRM);
  RETURN jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
END
$function$
$new$; END $guard$;
