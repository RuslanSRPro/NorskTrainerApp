-- 20261114130000_d10_job_stage2_v1  (C-1114-05, decided 14.11.2026)
-- Two-stage job, the "stop" for stage 2 and the synonyms inside the same job.
--  * Stage-2 items are listed explicitly: private.d10_job_stage2_items_v1 (synonym targets) and the existing
--    private.d10_job_family_injections_v1 (family 360). public.d10_item_stage2_v1(item) answers "stage 2?".
--  * Steps that create new items or candidates work only on stage-1 items: lexical homonyms (R8/R9 candidates and
--    the existing R9 cards), POS clones, family 360 roots, synonym collection (NAOB + Bokmål).
--  * d10_job_stage2_synonyms_v1: at the start of stage 2 the synonyms of the stage-1 items are collected and their
--    targets become items of THE SAME job (full chain); not in catalog / no card -> the resolver, as before.
--  * d10_synonym_after_job_v1: no second collection, in-job targets -> enrichment_done, not force-dispatched again.
-- Old jobs and synonym child jobs: no stage-2 items -> unchanged behaviour.
-- Function bodies below are the live texts of 14.11.2026 (backup 538) with only the marked lines added.

CREATE TABLE IF NOT EXISTS private.d10_job_stage2_items_v1 (
  item_id uuid PRIMARY KEY REFERENCES public.lexeme_processing_items(id) ON DELETE CASCADE,
  job_id uuid NOT NULL,
  origin text NOT NULL CHECK (origin IN ('synonym')),
  target_norm text,
  target_kind text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS d10_job_stage2_items_v1_job_idx ON private.d10_job_stage2_items_v1 (job_id);
ALTER TABLE private.d10_job_stage2_items_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_job_stage2_items_v1 FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON private.d10_job_stage2_items_v1 FROM anon, authenticated';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.d10_item_stage2_v1(p_item_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1114-05: an item added in stage 2 (synonym target or family 360 expression)
  SELECT EXISTS (SELECT 1 FROM private.d10_job_stage2_items_v1 s WHERE s.item_id = p_item_id)
      OR EXISTS (SELECT 1 FROM public.lexeme_processing_items i
                 JOIN private.d10_job_family_injections_v1 fi
                   ON fi.job_id = i.job_id AND fi.expression_id = i.expression_id
                 WHERE i.id = p_item_id);
$function$;
REVOKE ALL ON FUNCTION public.d10_item_stage2_v1(uuid) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_item_stage2_v1(uuid) FROM anon';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_item_stage2_v1(uuid) TO authenticated, service_role';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.d10_homograph_candidates_for_job_v1(p_job_id uuid, p_limit integer DEFAULT 20)
 RETURNS TABLE(item_id uuid, main_lexeme_id uuid, lemma text, pos text, main_article_ids bigint[], article_id bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH tok AS (
    SELECT DISTINCT ON (i.lexeme_id) i.id AS item_id, l.id AS lexeme_id, l.lemma, l.pos
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.current_stage = 'semantic_audit'
      -- promoted in this job OR already verified (skipped checks): every
      -- analysed word gets the full picture (R9-auto, 14.10.2026)
      AND (i.result_summary->>'promotion_status' = 'promoted' OR i.status = 'done')
      AND l.homograph_key = ''
      AND l.pos IN ('verb', 'noun', 'adjective', 'determiner')
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      AND NOT public.d10_item_stage2_v1(i.id)
    ORDER BY i.lexeme_id, i.id
  ),
  arts AS (
    -- rejected homographs of the main card's binding
    SELECT t.item_id, t.lexeme_id, x::bigint AS article_id
    FROM tok t
    JOIN private.authoritative_morphology_article_bindings_v2 b
      ON b.lexeme_id = t.lexeme_id AND b.is_active AND b.pos = t.pos
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(b.evidence->'rejectedHomographArticleIds') = 'array'
           THEN b.evidence->'rejectedHomographArticleIds' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
    UNION
    -- article candidates of the Ordbøkene token check of this item
    SELECT t.item_id, t.lexeme_id, x::bigint
    FROM tok t
    JOIN public.lexeme_source_checks sc
      ON sc.item_id = t.item_id AND sc.source = 'Ordbokene' AND sc.query_type = 'token'
     AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'candidate_article_ids') = 'array'
           THEN sc.evidence->'raw_preview'->'candidate_article_ids' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
  )
  SELECT a.item_id, a.lexeme_id, t.lemma, t.pos,
         public.d10_lexeme_article_ids_v1(a.lexeme_id), a.article_id
  FROM arts a JOIN tok t ON t.item_id = a.item_id
  WHERE NOT (a.article_id = ANY (public.d10_lexeme_article_ids_v1(a.lexeme_id)))
    -- C-1113-17 (D17): a decision counts only if it was made within THIS analysis (after the job started);
    -- older decisions (skipped / r8_same_forms) are decided again from the fresh article
    AND NOT EXISTS (SELECT 1 FROM private.d10_homograph_article_decisions_v1 d
                    WHERE d.main_lexeme_id = a.lexeme_id AND d.article_id = a.article_id
                      AND d.decided_at >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id))
    -- C-1113-22: articles of existing R9 cards (homograph_key <> '') are decided again too (R9 -> R8 possible);
    -- only an article bound to another main card of this lemma and part of speech stays out
    AND NOT EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 ob
                    JOIN public.lexemes ol ON ol.id = ob.lexeme_id
                    WHERE ob.article_id = a.article_id AND ob.is_active
                      AND ol.lemma = t.lemma AND ol.pos = t.pos AND coalesce(ol.homograph_key, '') = '')
  ORDER BY a.lexeme_id, a.article_id
  LIMIT greatest(1, least(coalesce(p_limit, 20), 100));
$function$;

CREATE OR REPLACE FUNCTION public.d10_existing_homograph_cards_for_job_v1(p_job_id uuid)
 RETURNS TABLE(card_lexeme_id uuid, main_lexeme_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT DISTINCT c.id, m.id
  FROM public.lexeme_processing_items i
  JOIN public.lexemes m ON m.id = i.lexeme_id AND m.homograph_key = ''
  JOIN public.lexemes c ON c.lemma = m.lemma AND c.pos = m.pos AND c.homograph_key <> ''
    AND c.dictionary_status IS DISTINCT FROM 'excluded'  -- d10_skip_excluded (20.10.2026)
  WHERE i.job_id = p_job_id AND i.match_type = 'token'
    AND i.current_stage = 'semantic_audit'
    AND (i.result_summary->>'promotion_status' = 'promoted' OR i.status = 'done')
    -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
    AND NOT public.d10_item_stage2_v1(i.id)
    AND NOT EXISTS (SELECT 1 FROM private.d10_job_homograph_injections_v1 j
                    WHERE j.job_id = p_job_id AND j.card_lexeme_id = c.id)
    AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                    WHERE o.job_id = p_job_id AND o.lexeme_id = c.id);
$function$;

CREATE OR REPLACE FUNCTION public.expand_multi_pos_occurrences_for_job(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare
  v_item record;
  v_pos_array text[];
  v_new_item_id uuid;
  v_cloned integer := 0;
  v_i integer;
  v_target_pos text;
  v_official_pos text;
  v_official_article_id text;
  v_official_count integer;
  v_is_text_job boolean;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_job_id::text, 1010));
  -- D10 plan B1: text job = the analyzer ran with mode text
  -- (summary.isolated_mode = false). Missing flag (legacy jobs) keeps the
  -- previous behaviour.
  select coalesce((j.summary->>'isolated_mode')::boolean = false, false)
    into v_is_text_job
  from public.lexeme_processing_jobs j where j.id = p_job_id;
  v_is_text_job := coalesce(v_is_text_job, false);
  for v_item in
    select
      i.id as item_id,
      i.pos as existing_pos,
      i.normalized_lemma,
      i.result_summary->'resolved_features'->>'disambiguation_rule' as context_rule,
      jsonb_object_agg(
        sc.source,
        jsonb_build_object(
          'status', sc.status,
          'quality', sc.quality,
          'found', sc.found,
          'registered_entry', sc.registered_entry,
          'whole_unit_match', sc.whole_unit_match,
          'component_match', sc.component_match,
          'usage_match', sc.usage_match,
          'authoritative_relations', coalesce(sc.authoritative_relations, '[]'::jsonb),
          'evidence', sc.evidence
        )
      ) as verification_evidence
    from public.lexeme_processing_items i
    join public.lexeme_source_checks sc
      on sc.item_id = i.id
    where i.job_id = p_job_id
      and i.expression_id is null
      and i.match_type = 'token'
      and sc.status in ('done', 'partial')
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      and not public.d10_item_stage2_v1(i.id)
    group by i.id, i.pos, i.normalized_lemma,
      i.result_summary->'resolved_features'->>'disambiguation_rule'
  loop
    -- ФИКС (11.08.2026): добавлен второй аргумент v_item.normalized_lemma
    -- — extract_all_pos_from_source_evidence теперь требует лемму для
    -- lemma-anchored извлечения (см. её собственный комментарий, случай
    -- "blå"→ложный verb от чужой статьи "bla" на той же странице).
    v_pos_array := public.extract_all_pos_from_source_evidence(v_item.verification_evidence, v_item.normalized_lemma);

    -- A single exact Bokmål article with a verified POS can resolve an
    -- analyzer's missing POS. Never override an explicit analyzer POS or
    -- conflicting/multiple extracted POS values.
    if nullif(v_item.existing_pos, '') is null then
      select
        min(sc.evidence #>> '{raw_preview,pos}'),
        min(sc.evidence #>> '{raw_preview,article_ids,0}'),
        count(*)
      into v_official_pos, v_official_article_id, v_official_count
      from public.lexeme_source_checks sc
      where sc.item_id = v_item.item_id
        and sc.source = 'Ordbokene'
        and sc.query_type = 'token'
        and sc.status = 'done'
        and sc.registered_entry = true
        and sc.quality = 'strong'
        and sc.evidence #>> '{raw_preview,dictionary_code}' = 'bm'
        and sc.evidence #>> '{raw_preview,lookup_scope}' = 'e'
        and sc.evidence #>> '{raw_preview,candidate_article_count}' = '1'
        and sc.evidence #>> '{raw_preview,pos}' in
          ('noun', 'verb', 'adjective', 'determiner')
        and case
          when jsonb_typeof(sc.evidence #> '{raw_preview,article_ids}') = 'array'
          then jsonb_array_length(sc.evidence #> '{raw_preview,article_ids}') = 1
          else false
        end;

      if v_official_count = 1 and v_official_article_id is not null and
        (array_length(v_pos_array, 1) is null or
          (array_length(v_pos_array, 1) = 1 and v_pos_array[1] = v_official_pos)) then
        update public.lexeme_processing_items
        set pos = v_official_pos,
            result_summary = coalesce(result_summary, '{}'::jsonb) ||
              jsonb_build_object(
                'pos_source', 'ordbokene_single_exact_article',
                'pos_article_id', v_official_article_id,
                'pos_version', 'd10_exact_article_v1'
              ),
            updated_at = now()
        where id = v_item.item_id
          and nullif(pos, '') is null
          and lexeme_id is null
          and current_stage in ('source_checks', 'admission_gate');
        if found then
          continue;
        end if;
      end if;
    end if;

    if nullif(v_item.existing_pos, '') is not null then
      v_pos_array := array(
        select p from unnest(v_pos_array) p
        where p is distinct from v_item.existing_pos
      );
    end if;

    if v_pos_array is null or array_length(v_pos_array, 1) is null then
      continue;
    end if;

    if nullif(v_item.existing_pos, '') is null then
      -- D10 11.11.2026 (agreed, d10_missing_pos_split_v1): several parts of speech in the evidence and
      -- none known -> the item takes the first one (its checks run again with it), the rest are cloned below.
      v_pos_array := array(select p from unnest(v_pos_array) p
                           where p in ('noun', 'verb', 'adjective', 'determiner'));
      if array_length(v_pos_array, 1) is null then
        continue;
      end if;
      update public.lexeme_processing_items
      set pos = v_pos_array[1],
          status = 'pending',
          current_stage = 'source_checks',
          attempt_count = 0,
          next_retry_at = null,
          last_error = null,
          result_summary = coalesce(result_summary, '{}'::jsonb) || jsonb_build_object(
            'pos_source', 'missing_pos_split',
            'pos_split_all', to_jsonb(v_pos_array),
            'pos_version', 'd10_missing_pos_split_v1'),
          updated_at = now()
      where id = v_item.item_id
        and nullif(pos, '') is null
        and lexeme_id is null
        and current_stage in ('source_checks', 'admission_gate');
      if not found then
        continue;
      end if;
      update public.lexeme_source_checks
      set status = 'pending', attempt_count = 0, evidence = '{}'::jsonb, urls = '[]'::jsonb,
          authoritative_relations = '[]'::jsonb, updated_at = now()
      where item_id = v_item.item_id;
      v_cloned := v_cloned + 1;
      v_item.existing_pos := v_pos_array[1];
      v_pos_array := v_pos_array[2:];
      if array_length(v_pos_array, 1) is null then
        continue;
      end if;
    end if;
    if false then
      null;
    elsif v_is_text_job
      and v_item.context_rule is not null
      and v_item.context_rule not like 'no_signal_fallback_%'
      and v_item.context_rule <> 'no_context_all_candidates_returned' then
      -- D10 plan B1 (rules R2/R3): in a text the analyzer chose this POS from
      -- context (e.g. preceded_by_subject_pronoun -> verb); only that POS is
      -- processed, no other-POS clones. A single word (word_list) keeps all
      -- POS (R1).
      -- TEMPORARY until the grammar graph: without a context signal
      -- (no_signal_fallback_*, no_context_all_candidates_returned) all POS
      -- found in the evidence are still offered, as for a single word.
      continue;
    else
      for v_i in 1 .. array_length(v_pos_array, 1) loop
        v_target_pos := v_pos_array[v_i];
        if v_target_pos not in ('noun', 'verb', 'adjective', 'determiner') then
          continue;
        end if;

        if exists (
          select 1 from public.lexeme_processing_items
          where job_id = p_job_id
            and normalized_lemma = v_item.normalized_lemma
            and pos = v_target_pos
        ) then
          continue;
        end if;

        insert into public.lexeme_processing_items (
          job_id, lexeme_id, raw_input, normalized_input, normalized_lemma,
          surface_form, pos, match_type, status, current_stage,
          attempt_count, max_attempts, next_retry_at, last_error,
          result_summary, created_at, started_at, finished_at, updated_at,
          expression_id
        )
        select
          job_id, null, raw_input, normalized_input, normalized_lemma,
          surface_form, v_target_pos, match_type, 'pending', 'source_checks',
          0, max_attempts, null, null,
          jsonb_build_object(
            'cloned_from_item_id', id,
            'clone_reason', 'multi_pos_evidence_expansion_known_pos',
            'clone_version', 'd10_pos_isolation_v1',
            'candidate_provenance', v_item.verification_evidence
          ),
          now(), null, null, now(),
          null
        from public.lexeme_processing_items
        where id = v_item.item_id
        returning id into v_new_item_id;

        insert into public.lexeme_source_checks (
          job_id, item_id, lexeme_id, source, stage, query, query_type,
          status, attempt_count, max_attempts, evidence, urls,
          authoritative_relations, surface_form, created_at, updated_at
        )
        select lsc.job_id, v_new_item_id, null, lsc.source, lsc.stage,
          lsc.query, lsc.query_type, 'pending', 0, lsc.max_attempts,
          '{}'::jsonb, '[]'::jsonb, '[]'::jsonb, lsc.surface_form,
          now(), now()
        from public.lexeme_source_checks lsc
        where lsc.item_id = v_item.item_id;

        v_cloned := v_cloned + 1;
      end loop;
    end if;
  end loop;

  if v_cloned > 0 then
    update public.lexeme_processing_jobs j
    set total_items = (select count(*) from public.lexeme_processing_items i where i.job_id = p_job_id),
        updated_at = now()
    where j.id = p_job_id;
  end if;
  return v_cloned;
end;
$function$;

CREATE OR REPLACE FUNCTION public.d10_family_dictionary_roots_page_v3(p_job_id uuid, p_limit integer DEFAULT 2)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_roots jsonb;
  v_total integer;
  v_started timestamptz;
BEGIN
  IF p_job_id IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 10 THEN
    RAISE EXCEPTION 'INVALID_FAMILY_DICTIONARY_REQUEST';
  END IF;
  -- C-1113-11: start of this analysis (rule D15); only journal rows written after it count as done
  SELECT j.created_at INTO v_started FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF v_started IS NULL THEN RAISE EXCEPTION 'FAMILY_DICTIONARY_JOB_NOT_FOUND'; END IF;

  WITH verified_roots AS MATERIALIZED (
    SELECT DISTINCT l.id AS lexeme_id, l.lemma, l.pos::text AS pos,
      root_article.article_id::bigint AS article_id
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id AND l.pos = 'verb'
    JOIN public.lexeme_source_checks sc ON sc.item_id = i.id
      AND sc.job_id = p_job_id AND sc.source = 'Ordbokene'
      AND sc.status = 'done' AND sc.found IS TRUE
      AND sc.registered_entry IS TRUE AND sc.whole_unit_match IS TRUE
      AND sc.query_type = 'token'
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
        THEN sc.evidence->'raw_preview'->'article_ids' ELSE '[]'::jsonb END
    ) AS root_article(article_id)
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.status = 'done' AND i.current_stage = 'semantic_audit'
      AND i.result_summary->>'promotion_status' = 'promoted'
      AND lower(btrim(i.normalized_lemma)) = lower(btrim(l.lemma))
      AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
      AND sc.evidence->'raw_preview'->>'pos' = l.pos
      AND lower(btrim(sc.evidence->'raw_preview'->>'canonical_lemma')) = lower(btrim(l.lemma))
      AND CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
        THEN jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') = 1
          OR (jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') > 1
              AND sc.evidence->'raw_preview'->>'article_selection' = 'bound_lexeme_article_set')
        ELSE false END
      AND root_article.article_id ~ '^[0-9]+$'
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      AND NOT public.d10_item_stage2_v1(i.id)
  ), flagged AS (
    SELECT r.*,
      -- C-1113-11: existing bindings no longer skip the root; done / failed count only within this analysis
      (NOT EXISTS (SELECT 1 FROM private.d10_family_dictionary_runs_v1 d
          WHERE d.root_lexeme_id = r.lexeme_id AND d.article_id = r.article_id
            AND ((d.status IN ('done', 'failed') AND d.updated_at >= v_started)
                 OR (d.status = 'retry' AND d.updated_at > now() - interval '2 minutes')))) AS need_ordbokene,
      (NOT EXISTS (SELECT 1 FROM private.d10_family_naob_runs_v1 n
          WHERE n.root_lexeme_id = r.lexeme_id
            AND ((n.status IN ('done', 'failed') AND n.updated_at >= v_started)
                 OR (n.status = 'retry' AND n.updated_at > now() - interval '2 minutes')))) AS need_naob
    FROM verified_roots r
  ), need AS (
    -- NAOB is per verb, not per article: one row per verb carries it
    SELECT f.lexeme_id, f.lemma, f.pos, f.article_id, f.need_ordbokene,
      f.need_naob AND f.article_id = min(f.article_id) OVER (PARTITION BY f.lexeme_id) AS need_naob
    FROM flagged f
  ), todo AS (
    SELECT * FROM need WHERE need_ordbokene OR need_naob
  )
  SELECT (SELECT count(*) FROM todo),
    coalesce((SELECT jsonb_agg(jsonb_build_object('lexeme_id', t.lexeme_id, 'lemma', t.lemma, 'pos', t.pos,
        'article_id', t.article_id, 'need_ordbokene', t.need_ordbokene, 'need_naob', t.need_naob)
        ORDER BY t.lemma, t.article_id)
      FROM (SELECT * FROM todo ORDER BY lemma, article_id LIMIT p_limit) t), '[]'::jsonb)
  INTO v_total, v_roots;

  RETURN jsonb_build_object('ok', true, 'roots', v_roots,
    'remaining', greatest(v_total - jsonb_array_length(v_roots), 0),
    'job_started_at', v_started);
END;
$function$;

CREATE OR REPLACE FUNCTION public.d10_inject_verified_job_family_page_v1(p_job_id uuid, p_limit integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_status text;
  v_candidate record;
  v_item_id uuid;
  v_claimed integer;
  v_added integer := 0;
  v_has_more boolean;
BEGIN
  IF p_job_id IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'INVALID_FAMILY_PAGE_REQUEST';
  END IF;
  -- Serialize the ledger and job count with every retry for this job.
  SELECT j.status::text INTO v_status
  FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id FOR UPDATE;
  IF v_status IS NULL OR v_status NOT IN ('processing', 'ready', 'done', 'partial') THEN
    RAISE EXCEPTION 'FAMILY_JOB_NOT_PROCESSING';
  END IF;

  FOR v_candidate IN
    WITH verified_roots AS MATERIALIZED (
      SELECT DISTINCT i.lexeme_id AS root_lexeme_id,
        root_article.article_id::bigint AS article_id
      FROM public.lexeme_processing_items i
      JOIN public.lexemes l ON l.id = i.lexeme_id AND l.pos = 'verb'
      JOIN public.lexeme_source_checks sc ON sc.item_id = i.id
        AND sc.job_id = p_job_id AND sc.source = 'Ordbokene'
        AND sc.status = 'done' AND sc.found IS TRUE
        AND sc.registered_entry IS TRUE AND sc.whole_unit_match IS TRUE
        AND sc.query_type = 'token'
      -- D10 plan C (A1 follow-up): every article of the evidence is a root
      -- (one article as before, or a bound article set, see below).
      CROSS JOIN LATERAL jsonb_array_elements_text(
        CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
          THEN sc.evidence->'raw_preview'->'article_ids' ELSE '[]'::jsonb END
      ) AS root_article(article_id)
      WHERE i.job_id = p_job_id AND i.match_type = 'token'
        AND i.status = 'done' AND i.current_stage = 'semantic_audit'
        AND i.result_summary->>'promotion_status' = 'promoted'
        AND lower(btrim(i.normalized_lemma)) = lower(btrim(l.lemma))
        AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
        AND sc.evidence->'raw_preview'->>'pos' = l.pos
        AND lower(btrim(sc.evidence->'raw_preview'->>'canonical_lemma')) = lower(btrim(l.lemma))
        -- One article, or the bound article set of a homonym whose articles
        -- all belong to this lexeme (huske 24686 + 24687, rule R8).
        AND CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
          THEN jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') = 1
            OR (jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') > 1
                AND sc.evidence->'raw_preview'->>'article_selection' = 'bound_lexeme_article_set')
          ELSE false END
        AND root_article.article_id ~ '^[0-9]+$'
        -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
        AND NOT public.d10_item_stage2_v1(i.id)
    ), candidates AS (
      SELECT DISTINCT ON (b.expression_id) b.expression_id,
        b.root_lexeme_id,
        -- NAOB binding has no Ordbøkene article: the verb's own article (ledger needs one)
        coalesce(b.source_article_id, root.article_id) AS root_article_id,
        e.lemma, e.expression_subtype
      FROM verified_roots root
      JOIN private.lexeme360_expression_roots_v1 b
        ON b.root_lexeme_id = root.root_lexeme_id
       AND ((b.source_article_id = root.article_id
             AND b.dictionary_code = 'bm'
             AND b.source_kind = 'ordbokene_parent_article')
            -- D10 07.11.2026 (D10_naob_family_v1): NAOB expressions of the verb
            OR b.source_kind = 'naob_parent_article')
      JOIN public.expression_catalog e ON e.id = b.expression_id
      WHERE nullif(btrim(e.lemma), '') IS NOT NULL
        AND private.lexeme360_subtype_is_displayable_v1(e.expression_subtype, true)
        AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items existing
          WHERE existing.job_id = p_job_id AND existing.expression_id = e.id)
        AND NOT EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 prior
          WHERE prior.job_id = p_job_id AND prior.expression_id = e.id)
      ORDER BY b.expression_id, b.root_lexeme_id, b.source_article_id
    )
    SELECT * FROM candidates ORDER BY expression_id LIMIT p_limit
  LOOP
    INSERT INTO private.d10_job_family_injections_v1 (
      job_id, expression_id, root_lexeme_id, root_article_id
    ) VALUES (
      p_job_id, v_candidate.expression_id, v_candidate.root_lexeme_id,
      v_candidate.root_article_id
    ) ON CONFLICT (job_id, expression_id) DO NOTHING;
    GET DIAGNOSTICS v_claimed = ROW_COUNT;
    IF v_claimed = 0 THEN CONTINUE; END IF;

    INSERT INTO public.lexeme_processing_items (
      job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status,
      current_stage, attempt_count, max_attempts, result_summary
    ) VALUES (
      p_job_id, v_candidate.expression_id, NULL, v_candidate.lemma,
      lower(btrim(v_candidate.lemma)), lower(btrim(v_candidate.lemma)),
      v_candidate.lemma, 'expression', 'expression', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('match_strategy', 'lexeme360_family_injection',
        'expression_subtype', v_candidate.expression_subtype,
        'root_lexeme_id', v_candidate.root_lexeme_id,
        'root_article_id', v_candidate.root_article_id,
        'identity_source', 'family_binding_v2')
    ) RETURNING id INTO v_item_id;

    UPDATE private.d10_job_family_injections_v1 SET item_id = v_item_id
    WHERE job_id = p_job_id AND expression_id = v_candidate.expression_id;

    INSERT INTO public.lexeme_source_checks (
      job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls,
      verification_version
    ) SELECT p_job_id, v_item_id, NULL, source_name, 'lemma',
      lower(btrim(v_candidate.lemma)), v_candidate.lemma, 'expression',
      'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS sources(source_name);
    v_added := v_added + 1;
  END LOOP;

  IF v_added > 0 THEN
    UPDATE public.lexeme_processing_jobs j
    SET total_items = (SELECT count(*) FROM public.lexeme_processing_items i
                       WHERE i.job_id = p_job_id), updated_at = now()
    WHERE j.id = p_job_id;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id AND l.pos = 'verb'
    JOIN public.lexeme_source_checks sc ON sc.item_id = i.id
      AND sc.job_id = p_job_id AND sc.source = 'Ordbokene'
      AND sc.status = 'done' AND sc.found IS TRUE
      AND sc.registered_entry IS TRUE AND sc.whole_unit_match IS TRUE
      AND sc.query_type = 'token'
    JOIN private.lexeme360_expression_roots_v1 b ON b.root_lexeme_id = l.id
      AND ((b.dictionary_code = 'bm'
            AND b.source_kind = 'ordbokene_parent_article'
            AND b.source_article_id::text IN (
              SELECT jsonb_array_elements_text(sc.evidence->'raw_preview'->'article_ids')))
           -- D10 07.11.2026 (D10_naob_family_v1): NAOB expressions of the verb
           OR b.source_kind = 'naob_parent_article')
    JOIN public.expression_catalog e ON e.id = b.expression_id
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.status = 'done' AND i.current_stage = 'semantic_audit'
      AND i.result_summary->>'promotion_status' = 'promoted'
      AND lower(btrim(i.normalized_lemma)) = lower(btrim(l.lemma))
      AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
      AND sc.evidence->'raw_preview'->>'pos' = l.pos
      AND lower(btrim(sc.evidence->'raw_preview'->>'canonical_lemma')) = lower(btrim(l.lemma))
      AND CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
        THEN jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') = 1
          OR (jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') > 1
              AND sc.evidence->'raw_preview'->>'article_selection' = 'bound_lexeme_article_set')
        ELSE false END
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      AND NOT public.d10_item_stage2_v1(i.id)
      AND nullif(btrim(e.lemma), '') IS NOT NULL
        AND private.lexeme360_subtype_is_displayable_v1(e.expression_subtype, true)
      AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items existing
        WHERE existing.job_id = p_job_id AND existing.expression_id = e.id)
      AND NOT EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 prior
        WHERE prior.job_id = p_job_id AND prior.expression_id = e.id)
  ) INTO v_has_more;

  IF NOT v_has_more THEN
    INSERT INTO private.synonym_family_completed_v1(job_id) VALUES(p_job_id) ON CONFLICT(job_id) DO UPDATE SET checked_at=now();
  END IF;
  RETURN jsonb_build_object('ok', true, 'added', v_added,
    'has_more', v_has_more, 'version', 'd10_verified_verb_family_v4');
END;
$function$;

CREATE OR REPLACE FUNCTION public.d10_synonym_collect_job_v1(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_version text;
  v_run uuid:=gen_random_uuid();
  v_depth integer;
  v_count integer;
BEGIN
  SELECT pipeline_version INTO STRICT v_version FROM public.synonym_pipeline_config WHERE singleton;
  SELECT CASE WHEN j.input_type = 'synonym_candidate' THEN 1 ELSE 0 END INTO v_depth
  FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF v_depth IS NULL THEN RETURN 0; END IF;

  WITH src AS (
    SELECT DISTINCT ON (i.expression_id, g.id)
      i.id AS item_id, i.expression_id, g.id AS gloss_id, g.naob_slug, g.anchor_id,
      g.gloss_text, g.context_label, g.normalized_key
    FROM public.lexeme_processing_items i
    JOIN public.naob_expression_glosses g
      ON g.normalized_key = lower(btrim(regexp_replace(coalesce(i.normalized_lemma, ''), '\\s+', ' ', 'g')))
     AND g.gloss_type = 'direct' AND g.gloss_text IS NOT NULL
    WHERE i.job_id = p_job_id AND i.match_type = 'expression' AND i.expression_id IS NOT NULL
      -- C-1114-04 (decided 14.11): synonyms only from the stage-1 items; the family 360 expressions added in
      -- stage 2 give no synonym candidates (depth 1)
      -- C-1114-05: and the synonym items of stage 2 (one check for both kinds of stage-2 items)
      AND NOT public.d10_item_stage2_v1(i.id)
      AND EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 checked
        WHERE checked.job_id=i.job_id AND checked.item_id=i.id AND checked.chain='naob_synonyms' AND checked.status='done')
    ORDER BY i.expression_id, g.id, i.id
  ), ins AS (
    INSERT INTO public.synonym_candidate_queue AS c (
      last_seen_collection, gloss_id, pipeline_version, source_entity_type, source_entity_id,
      source_sense_anchor, naob_slug, naob_gloss, context_label,
      target_text, target_kind, origin_depth, stage1_status,
      synonym_group_key, root_synonym_lemma, source_job_id, source_item_id, dispatch_status,
      verification_evidence)
    SELECT v_run, s.gloss_id, v_version, 'expression', s.expression_id,
      s.anchor_id, s.naob_slug, s.gloss_text, s.context_label,
      t.term, CASE WHEN t.term ~ ' ' THEN 'expression' ELSE 'lexeme' END, v_depth,
      CASE WHEN t.term ~ ' ' THEN 'awaiting_target_resolution' ELSE 'candidate' END,
      s.naob_slug || '#' || coalesce(s.anchor_id, ''), s.normalized_key, p_job_id, s.item_id,
      CASE WHEN v_depth > 0 THEN 'deferred_depth' ELSE 'pending' END,
      jsonb_build_object('collected_by', 'd10_synonym_collect_job_v1', 'gloss_part', t.ord,
        'pos_policy', 'not_guessed_verifier_decides')
    FROM src s CROSS JOIN LATERAL public.d10_synonym_gloss_terms_v1(s.gloss_text, s.normalized_key) t
    ON CONFLICT (gloss_id, lower(btrim(target_text)), pipeline_version) WHERE gloss_id IS NOT NULL
    DO UPDATE SET source_active=true,last_seen_collection=EXCLUDED.last_seen_collection,
      naob_gloss=EXCLUDED.naob_gloss,context_label=EXCLUDED.context_label,
      source_sense_anchor=EXCLUDED.source_sense_anchor,source_job_id=EXCLUDED.source_job_id,source_item_id=EXCLUDED.source_item_id,
      origin_depth=least(c.origin_depth,EXCLUDED.origin_depth),
      dispatch_status=CASE WHEN NOT c.source_active OR (c.dispatch_status='deferred_depth' AND EXCLUDED.origin_depth=0)
        THEN EXCLUDED.dispatch_status ELSE c.dispatch_status END,updated_at=now()
    RETURNING 1
  )
  SELECT count(*)::integer INTO v_count FROM ins;
  -- Retire disappeared terms only after successful source extraction; never on a network failure.
  UPDATE public.synonym_candidate_queue c SET source_active=false,updated_at=now()
  WHERE c.source_entity_type='expression' AND c.gloss_id IS NOT NULL AND c.pipeline_version=v_version
    AND coalesce(c.source_sense_anchor,'') NOT LIKE 'sib:%' AND c.last_seen_collection IS DISTINCT FROM v_run AND c.source_active
    AND EXISTS(SELECT 1 FROM public.lexeme_processing_items i JOIN private.d10_job_enrichment_item_state_v1 s
      ON s.job_id=i.job_id AND s.item_id=i.id AND s.chain='naob_synonyms' AND s.status IN ('done','no_data')
      WHERE i.job_id=p_job_id AND i.expression_id=c.source_entity_id
        -- C-1114-04: a family expression of stage 2 was not collected here, so its earlier candidates stay active
        AND NOT public.d10_item_stage2_v1(i.id));
  INSERT INTO private.synonym_collection_state_v1(entity_type,entity_id,job_id,status,reason)
  SELECT 'expression',i.expression_id,p_job_id,
    CASE WHEN bool_or(s.status IN ('done','no_data')) THEN 'complete'
         WHEN bool_or(s.status='failed') THEN 'error' ELSE 'waiting' END,
    CASE WHEN bool_or(s.status IN ('done','no_data')) THEN
      CASE WHEN EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.source_entity_type='expression'
        AND c.source_entity_id=i.expression_id AND c.source_active) THEN 'candidates_collected' ELSE 'no_candidates_in_source' END
      ELSE 'source_extraction_incomplete' END
  FROM public.lexeme_processing_items i LEFT JOIN private.d10_job_enrichment_item_state_v1 s
    ON s.job_id=i.job_id AND s.item_id=i.id AND s.chain='naob_synonyms'
  WHERE i.job_id=p_job_id AND i.expression_id IS NOT NULL
    -- C-1114-05: no collection state for stage-2 items (they were not collected)
    AND NOT public.d10_item_stage2_v1(i.id)
  GROUP BY i.expression_id
  ON CONFLICT(entity_type,entity_id) DO UPDATE SET job_id=EXCLUDED.job_id,status=EXCLUDED.status,
    reason=EXCLUDED.reason,checked_at=now();
  RETURN v_count;
END
$function$;

CREATE OR REPLACE FUNCTION public.d10_synonym_bm_collect_job_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_depth integer;
  r record;
  v jsonb;
  v_words integer := 0;
  v_cands integer := 0;
  v_waiting integer := 0;
BEGIN
  IF NOT coalesce((SELECT after_analysis_enabled FROM public.synonym_bm_config_v1 WHERE singleton), false) THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'disabled');
  END IF;
  SELECT CASE WHEN j.input_type = 'synonym_candidate' THEN 1 ELSE 0 END INTO v_depth
  FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF v_depth IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;
  -- C-1114-05: at the start of stage 2 (summary.job_stage = 2) the stage-1 words are collected while the job runs
  IF NOT EXISTS (SELECT 1 FROM public.lexeme_processing_jobs WHERE id=p_job_id
      AND (status IN ('completed','needs_manual_review') OR summary->>'job_stage'='2')) THEN
    RETURN jsonb_build_object('ok',true,'skipped','job_not_finished');
  END IF;
  FOR r IN SELECT DISTINCT i.lexeme_id FROM public.lexeme_processing_items i
           JOIN public.lexemes l ON l.id = i.lexeme_id
           WHERE i.job_id = p_job_id AND l.pos IN ('verb', 'noun', 'adjective', 'adverb')
             -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
             AND NOT public.d10_item_stage2_v1(i.id)
  LOOP
    v := public.d10_synonym_bm_collect_lexeme_v1(r.lexeme_id, p_job_id, v_depth);
    UPDATE public.synonym_bm_word_v1 SET analysis_job_id=p_job_id WHERE lexeme_id=r.lexeme_id;
    v_words := v_words + 1;
    v_cands := v_cands + coalesce((v->>'candidates')::integer, 0);
    IF jsonb_array_length(coalesce(v->'missing', '[]'::jsonb)) > 0 THEN v_waiting := v_waiting + 1; END IF;
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'words', v_words, 'candidates', v_cands, 'waiting_article', v_waiting);
END
$function$;

CREATE OR REPLACE FUNCTION public.d10_synonym_after_job_v1(p_job_id uuid)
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
$function$;

CREATE OR REPLACE FUNCTION public.d10_job_stage2_synonyms_v1(p_job_id uuid)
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
--  * word without a card / expression not in the catalog: the resolver, as before (afterwards a child job).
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
              ELSE c.verification_evidence END,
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
        IF v_known = 0 THEN
          -- as d10_synonym_dispatch_v1: a word without a card goes to the resolver (its Ordbøkene articles)
          INSERT INTO public.synonym_expression_resolution_v1 AS x (norm_text, status, kind)
          VALUES (r.norm, 'queued', 'word')
          ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', kind = 'word', attempts = 0, rounds = 0,
            next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
          WHERE x.status IN ('failed', 'resolved');
          UPDATE public.synonym_candidate_queue c SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now()
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'lexeme';
          v_resolver := v_resolver + 1;
          CONTINUE;
        END IF;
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
$function$;
REVOKE ALL ON FUNCTION public.d10_job_stage2_synonyms_v1(uuid) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_job_stage2_synonyms_v1(uuid) FROM anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_job_stage2_synonyms_v1(uuid) TO service_role';
  END IF;
END $$;
