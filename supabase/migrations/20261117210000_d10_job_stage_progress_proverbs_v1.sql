-- 20261117210000_d10_job_stage_progress_proverbs_v1.sql
-- C-1117-20 (agreed 17.11.2026, package "main sense of the card", part 3): the analysis header counts proverbs on
-- their own line: "words 3 . expressions 4 . proverbs 1". A proverb = an item whose expression has
-- expression_catalog.category = 'proverb' (set by the expression classifier). Stage 1: proverbs of the text (were in
-- "expressions"); stage 2: proverbs of a noun's 360 family (were in "family"). Totals and percent are unchanged.
-- A new expression of this text is classified after the job (cron), so during its first analysis it is counted as an
-- expression; on the next analysis it is counted as a proverb.
-- Guard: stops if the live get_job_stage_progress_v1 is not the one of 20261114180000 (whitespace ignored).
BEGIN;

DO $guard$
DECLARE v_key text;
BEGIN
  SELECT md5(regexp_replace(p.prosrc, '\s+', '', 'g')) INTO v_key FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'get_job_stage_progress_v1';
  IF v_key IS DISTINCT FROM 'd9a468e250fda419fa022c2f606be3a2' THEN
    RAISE EXCEPTION 'BASE_CHANGED: get_job_stage_progress_v1 key %', v_key;
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.get_job_stage_progress_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_job record;
  v_sup record;
  v_stage2_running boolean;
  v_job_stage integer;
  v_done boolean;
  v_two_stage boolean;
  v_chain_total integer;
  v_chain_label text;
  v_chain_key text;
  v_frac numeric := 0;
  v_cur_total integer := 0;
  v_cur_done integer := 0;
  v_step text;
  v_pct numeric := 0;
  v_s1 jsonb;
  v_s2 jsonb;
  v_overall numeric;
BEGIN
  SELECT j.id, j.status, j.input_type, coalesce(j.summary, '{}'::jsonb) AS summary INTO v_job
  FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT p.stage, p.enrichment_chain_index, coalesce(p.enrichment_offsets, '{}'::jsonb) AS offs INTO v_sup
  FROM public.pipeline_supervisor_state p WHERE p.job_id = p_job_id;

  v_done := coalesce(v_sup.stage, '') IN ('done', 'needs_manual_review')
            OR v_job.status IN ('completed', 'needs_manual_review', 'failed', 'cancelled');
  v_stage2_running := coalesce(v_sup.offs->>'__d10_stage2_v1__', '') = '1';
  v_job_stage := CASE WHEN v_stage2_running OR v_job.summary->>'job_stage' = '2' THEN 2 ELSE 1 END;
  v_two_stage := coalesce(v_job.input_type, '') <> 'synonym_candidate'
                 AND (v_job_stage = 2 OR NOT v_done);
  SELECT count(*) INTO v_chain_total FROM public.pipeline_enrichment_chains;

  -- items of the job by stage and kind; checked = the source checks / promotion of the item are finished
  -- C-1114-12 (decided 14.11): words = the words of the request (one per word of the text), homonyms = everything else
  -- that came from the same word (other parts of speech, R9 cards of the same part of speech, clones); the sum is the
  -- same (lys: 1 word + 4 homonyms = 5 items)
  WITH base AS (
    SELECT i.id, i.status, i.created_at,
      CASE
        WHEN EXISTS (SELECT 1 FROM private.d10_job_stage2_items_v1 s WHERE s.item_id = i.id) THEN 'synonyms'
        WHEN EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 fi
                     WHERE fi.job_id = i.job_id AND fi.expression_id = i.expression_id) THEN 'family'
        WHEN i.match_type = 'expression' OR i.expression_id IS NOT NULL THEN 'expressions'
        ELSE 'token'
      END AS k0,
      -- C-1117-20: a proverb (expression_catalog.category, set by the classifier) is counted on its own line
      EXISTS (SELECT 1 FROM public.expression_catalog ec
              WHERE ec.id = i.expression_id AND ec.category = 'proverb') AS is_proverb,
      lower(btrim(coalesce(nullif(i.raw_input, ''), nullif(i.normalized_input, ''), i.normalized_lemma, ''))) AS word_key,
      coalesce(i.result_summary->>'match_strategy' = 'homograph_card' OR i.result_summary ? 'cloned_from_item_id', false) AS secondary
    FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id
  ), it AS (
    SELECT b.id, b.status,
      CASE WHEN b.k0 = 'expressions' AND b.is_proverb THEN 'proverbs'
           WHEN b.k0 = 'family' AND b.is_proverb THEN 'family_proverbs'
           WHEN b.k0 <> 'token' THEN b.k0
           WHEN row_number() OVER (PARTITION BY b.k0, b.word_key ORDER BY b.secondary, b.created_at, b.id) = 1 THEN 'words'
           ELSE 'homonyms' END AS kind
    FROM base b
  ), agg AS (
    SELECT kind, count(*)::int AS total,
      count(*) FILTER (WHERE status IN ('done', 'failed', 'skipped', 'partial'))::int AS checked
    FROM it GROUP BY kind
  )
  SELECT
    jsonb_build_object(
      'words', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'words'), '{"total":0,"checked":0}'),
      'expressions', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'expressions'), '{"total":0,"checked":0}'),
      'homonyms', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'homonyms'), '{"total":0,"checked":0}'),
      'proverbs', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'proverbs'), '{"total":0,"checked":0}')),
    jsonb_build_object(
      'family', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'family'), '{"total":0,"checked":0}'),
      'proverbs', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'family_proverbs'), '{"total":0,"checked":0}'),
      'synonyms', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'synonyms'), '{"total":0,"checked":0}')),
    coalesce((SELECT sum(total) FROM agg WHERE (kind IN ('family', 'family_proverbs', 'synonyms')) = (v_job_stage = 2)), 0)::int,
    coalesce((SELECT sum(checked) FROM agg WHERE (kind IN ('family', 'family_proverbs', 'synonyms')) = (v_job_stage = 2)), 0)::int
  INTO v_s1, v_s2, v_cur_total, v_cur_done;

  -- the current chain and how far it is for the items of the current stage
  SELECT c.chain_key, c.display_label INTO v_chain_key, v_chain_label
  FROM public.pipeline_enrichment_chains c WHERE c.chain_index = coalesce(v_sup.enrichment_chain_index, 0);
  IF coalesce(v_sup.stage, '') = 'enrichment' AND v_chain_key IS NOT NULL THEN
    SELECT CASE WHEN count(*) = 0 THEN 0
                ELSE count(*) FILTER (WHERE s.status IN ('done', 'no_data', 'failed'))::numeric / count(*) END
      INTO v_frac
    FROM private.d10_job_enrichment_item_state_v1 s
    WHERE s.job_id = p_job_id AND s.chain = v_chain_key
      AND public.d10_item_stage2_v1(s.item_id) = (v_job_stage = 2);
  END IF;

  IF v_done THEN
    v_step := 'done'; v_pct := 100;
  ELSIF coalesce(v_sup.stage, '') = 'orchestrator' OR v_sup.stage IS NULL THEN
    v_step := 'checks';
    v_pct := CASE WHEN v_cur_total > 0 THEN 30.0 * v_cur_done / v_cur_total ELSE 0 END;
  ELSIF v_sup.stage = 'enrichment' THEN
    v_step := 'chains';
    v_pct := 30 + 60.0 * (least(coalesce(v_sup.enrichment_chain_index, 0), v_chain_total) + least(v_frac, 1))
             / greatest(v_chain_total, 1);
  ELSIF v_sup.stage = 'audit' THEN
    v_step := CASE WHEN coalesce(v_sup.offs->>'__d10_stage2_resolver_wait_v1__', '') = '1' THEN 'resolver' ELSE 'audit' END;
    v_pct := CASE WHEN v_step = 'resolver' THEN 95 ELSE 90 END;
  ELSE
    v_step := coalesce(v_sup.stage, 'checks'); v_pct := 0;
  END IF;
  v_pct := round(least(greatest(v_pct, 0), 100));

  v_overall := CASE
    WHEN v_done THEN 100
    WHEN NOT v_two_stage THEN v_pct
    WHEN v_job_stage = 2 THEN 50 + v_pct / 2
    ELSE v_pct / 2 END;

  RETURN jsonb_build_object(
    'job_stage', v_job_stage,
    'two_stage', v_two_stage,
    'overall_percent', round(v_overall),
    'step', v_step,
    'chain_index', coalesce(v_sup.enrichment_chain_index, 0),
    'chain_total', v_chain_total,
    'chain_label', v_chain_label,
    'stage1', jsonb_build_object(
      'state', CASE WHEN v_job_stage = 2 OR v_done THEN 'done' ELSE 'running' END,
      'percent', CASE WHEN v_job_stage = 2 OR v_done THEN 100 ELSE v_pct END,
      'completed_at', v_job.summary->>'stage1_completed_at',
      'items', v_s1),
    'stage2', jsonb_build_object(
      'state', CASE WHEN v_done AND v_job_stage = 2 THEN 'done' WHEN v_job_stage = 2 THEN 'running'
                    WHEN v_done THEN 'skipped' ELSE 'waiting' END,
      'percent', CASE WHEN v_done AND v_job_stage = 2 THEN 100 WHEN v_job_stage = 2 THEN v_pct ELSE 0 END,
      'items', v_s2,
      'synonyms', v_job.summary->'stage2_synonyms'));
END
$function$;

COMMIT;
