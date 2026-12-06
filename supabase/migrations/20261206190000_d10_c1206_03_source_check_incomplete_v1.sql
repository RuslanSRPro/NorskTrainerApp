-- 20261206190000_d10_c1206_03_source_check_incomplete_v1.sql  (C-1206-03, decided 06.12.2026)
-- A source that did not answer is asked again; after the attempts it is NEVER read as "not in the source".
--  1. public.d10_item_check_state_v1(item): {complete, unfinished[]} - one public entry for the completeness rule of
--     private.d10_item_checks_complete_v1 (C-1113-21 / C-1115-07); the promotion runs as service_role (C-1201-12).
--  2. promote_verification_results_for_job: a negative decision (not found / weak evidence / part of speech not
--     confirmed / family expression not verified) only on a complete check; otherwise, and when every check failed,
--     the item is closed as SOURCE_CHECK_INCOMPLETE (no refusal, card untouched).
--  3. d10_fail_stalled_promotion_items_v1: an item with a failed check -> SOURCE_CHECK_INCOMPLETE, not promotion_failed.
--  4. get_job_problem_items_v1: reason check_incomplete (with the sources) instead of not_confirmed.
--  5. private.d10_source_incomplete_units_v1 + trigger: the units whose latest analysis ended with an incomplete
--     check (new units and kept cards); the app lists them in «Проблемні слова» for a re-run; a later complete
--     analysis of the unit removes it. public.d10_source_incomplete_units_v1 reads the list.
-- Together with lexical-worker (adapters: an unfinished answer is a failed check -> retries) and the adapters of NAOB,
-- Lexin, Wiktionary (a page / dictionary / domain not read is not "not found").
-- Old data is not rewritten. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '120s';

CREATE OR REPLACE FUNCTION public.d10_item_check_state_v1(p_item_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- complete: the rule of private.d10_item_checks_complete_v1 (single owner); unfinished: the sources that have no
  -- finished answer (no row, not done / partial, error, Ordbøkene search fallback, check_incomplete), same conditions
  SELECT jsonb_build_object(
    'complete', coalesce(private.d10_item_checks_complete_v1(p_item_id), false),
    'unfinished', coalesce((
      SELECT jsonb_agg(src ORDER BY src)
      FROM unnest(ARRAY['NAOB', 'Ordbokene', 'Lexin', 'Språkrådet', 'Wiktionary']) src
      WHERE NOT EXISTS (
        SELECT 1 FROM public.lexeme_source_checks sc
        WHERE sc.item_id = p_item_id AND sc.source = src
          AND sc.status IN ('done', 'partial')
          AND coalesce(sc.quality, '') <> 'error'
          AND coalesce(sc.evidence->>'lookup_fallback', '') = ''
          AND coalesce(sc.evidence->'raw_preview'->>'lookup_fallback', '') = ''
          AND coalesce(sc.evidence->'raw_preview'->>'check_incomplete', '') = '')), '[]'::jsonb));
$function$;
REVOKE ALL ON FUNCTION public.d10_item_check_state_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_item_check_state_v1(uuid) TO service_role;

CREATE TABLE IF NOT EXISTS private.d10_source_incomplete_units_v1 (
  unit_kind text NOT NULL,                 -- word / expression
  text_key text NOT NULL,                  -- lower(btrim(lemma))
  pos_key text NOT NULL DEFAULT '',        -- part of speech of the item ('' = none)
  unit_text text NOT NULL,
  pos text,
  lexeme_id uuid,                          -- existing card kept as it was (null for a new unit)
  last_job_id uuid NOT NULL,
  last_item_id uuid NOT NULL,
  sources jsonb NOT NULL DEFAULT '[]'::jsonb,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (unit_kind, text_key, pos_key)
);
CREATE INDEX IF NOT EXISTS d10_source_incomplete_units_v1_updated ON private.d10_source_incomplete_units_v1 (updated_at DESC);

CREATE OR REPLACE FUNCTION private.d10_source_incomplete_track_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1206-03: keeps private.d10_source_incomplete_units_v1 in step with the items of every path (promotion, stalled
-- promotion, grey path of an existing card, fresh level of an existing expression). The latest result of the unit wins:
-- incomplete -> listed (sources, job); a promotion decision on a complete check -> removed.
DECLARE
  v_rs jsonb := coalesce(NEW.result_summary, '{}'::jsonb);
  v_incomplete boolean;
  v_kind text := CASE WHEN NEW.match_type = 'expression' OR NEW.expression_id IS NOT NULL THEN 'expression' ELSE 'word' END;
  v_text text := lower(btrim(coalesce(NEW.normalized_lemma, NEW.surface_form, '')));
  v_pos text := coalesce(nullif(NEW.pos, ''), '');
BEGIN
  IF v_text = '' THEN RETURN NULL; END IF;
  v_incomplete := v_rs->>'admission_reason' = 'SOURCE_CHECK_INCOMPLETE' OR v_rs->>'card_check_incomplete' = 'true';
  IF v_incomplete THEN
    INSERT INTO private.d10_source_incomplete_units_v1 AS u
      (unit_kind, text_key, pos_key, unit_text, pos, lexeme_id, last_job_id, last_item_id, sources, updated_at)
    VALUES (v_kind, v_text, v_pos, coalesce(NEW.normalized_lemma, NEW.surface_form), nullif(NEW.pos, ''),
      coalesce(NEW.lexeme_id, CASE WHEN coalesce(v_rs->>'card_lexeme_id', '') ~ '^[0-9a-f-]{36}$' THEN (v_rs->>'card_lexeme_id')::uuid END),
      NEW.job_id, NEW.id, coalesce(public.d10_item_check_state_v1(NEW.id)->'unfinished', '[]'::jsonb), now())
    ON CONFLICT (unit_kind, text_key, pos_key) DO UPDATE SET unit_text = EXCLUDED.unit_text, lexeme_id = EXCLUDED.lexeme_id,
      last_job_id = EXCLUDED.last_job_id, last_item_id = EXCLUDED.last_item_id, sources = EXCLUDED.sources,
      updated_at = now();
  ELSIF v_rs ? 'promotion_status'
        AND (OLD.result_summary IS NULL OR OLD.result_summary->>'promotion_status' IS DISTINCT FROM v_rs->>'promotion_status'
             OR OLD.result_summary->>'admission_reason' IS DISTINCT FROM v_rs->>'admission_reason'
             OR OLD.result_summary->>'card_action' IS DISTINCT FROM v_rs->>'card_action')
        AND coalesce(public.d10_item_check_state_v1(NEW.id)->>'complete', 'false') = 'true' THEN
    -- the same unit and part of speech; an entry of an EARLIER job also for another / no part of speech (a re-run
    -- splits by part of speech); another part of speech of THIS job that is still incomplete stays listed
    DELETE FROM private.d10_source_incomplete_units_v1 u
    WHERE u.unit_kind = v_kind AND u.text_key = v_text
      AND (u.pos_key = v_pos OR u.last_job_id <> NEW.job_id);
  END IF;
  RETURN NULL;
END
$function$;

DROP TRIGGER IF EXISTS d10_source_incomplete_track_v1 ON public.lexeme_processing_items;
CREATE TRIGGER d10_source_incomplete_track_v1
  AFTER UPDATE OF result_summary ON public.lexeme_processing_items
  FOR EACH ROW WHEN (OLD.result_summary IS DISTINCT FROM NEW.result_summary)
  EXECUTE FUNCTION private.d10_source_incomplete_track_v1();

CREATE OR REPLACE FUNCTION public.d10_source_incomplete_units_v1(p_limit integer DEFAULT 300, p_offset integer DEFAULT 0)
 RETURNS TABLE(unit_text text, unit_kind text, pos text, lexeme_id uuid, sources text[], last_job_id uuid, updated_at timestamptz)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1206-03: «Проблемні слова» → «Джерело не відповіло»: re-run from there (an ordinary analysis of the chosen units)
  SELECT u.unit_text, u.unit_kind, u.pos, u.lexeme_id,
    ARRAY(SELECT jsonb_array_elements_text(u.sources)), u.last_job_id, u.updated_at
  FROM private.d10_source_incomplete_units_v1 u
  ORDER BY u.updated_at DESC, u.unit_kind, u.text_key, u.pos_key
  LIMIT least(greatest(coalesce(p_limit, 300), 1), 1000) OFFSET greatest(coalesce(p_offset, 0), 0)
$function$;
REVOKE ALL ON FUNCTION public.d10_source_incomplete_units_v1(integer, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.d10_source_incomplete_units_v1(integer, integer) TO authenticated, service_role;

-- ===== promote_verification_results_for_job (live text 06.12 + C-1206-03) =====
CREATE OR REPLACE FUNCTION public.promote_verification_results_for_job(p_job_id uuid, p_limit integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare
  v_count integer := 0;
  v_item_ids uuid[];
  v_run_id text := 'verification-v5-full-refresh';
begin
  -- C-1201-02: keep the exact promoted page for publication after the data-changing CTE finishes.
  SELECT array_agg(page.id) INTO v_item_ids FROM (
    SELECT i.id FROM public.lexeme_processing_items i
    WHERE i.job_id=p_job_id AND i.current_stage='source_checks'
    ORDER BY i.id LIMIT greatest(1,least(coalesce(p_limit,10),50))
  ) page;
  -- C-1201-11/12: a dictionary-confirmed expression item without a catalog row gets one now and takes the expression
  -- branch below; the owner-rights public entry point (the promotion runs as service_role)
  PERFORM public.d10_bind_orphan_expression_items_v1(p_job_id, v_item_ids);
  with selected_items as materialized (
    select unnest(coalesce(v_item_ids,'{}'::uuid[])) as id
  ),

  job_pos_siblings as materialized (
    select distinct
      i.id as item_id,
      lower(btrim(i.normalized_lemma)) as normalized_lemma,
      nullif(i.pos, '') as pos
    from public.lexeme_processing_items i
    where i.job_id = p_job_id
      and nullif(btrim(i.normalized_lemma), '') is not null
      and exists (
        select 1
        from public.lexeme_source_checks sc
        where sc.item_id = i.id
          and sc.status in ('done', 'partial')
      )
  ),

  source_summary as (
    select
      i.id as item_id, i.lexeme_id, i.expression_id,
      i.normalized_lemma, i.surface_form, i.match_type, i.pos,
      max(case
        when sc.registered_entry = true and
          sc.evidence->>'original_quality' in ('registered_entry', 'structured_entry_match') then 5
        when sc.whole_unit_match = true and
          sc.evidence->>'original_quality' = 'structured_entry_match' then 4
        when sc.usage_match = true and
          sc.evidence->>'original_quality' in ('learner_dictionary', 'usage_example_match', 'normative_reference') then 3
        when sc.component_match = true then 2
        when sc.found = true then 1
        else 0
      end) as check_best_rank,
      string_agg(distinct sc.source, '+') filter (
        where sc.found = true and (
          (sc.registered_entry = true and sc.evidence->>'original_quality' in ('registered_entry', 'structured_entry_match'))
          or (sc.whole_unit_match = true and sc.evidence->>'original_quality' = 'structured_entry_match')
          or (sc.usage_match = true and sc.evidence->>'original_quality' in ('learner_dictionary', 'usage_example_match', 'normative_reference'))
        )
      ) as check_sources,
      jsonb_object_agg(sc.source, jsonb_build_object(
        'status', sc.status, 'quality', sc.quality, 'found', sc.found,
        'registered_entry', sc.registered_entry, 'whole_unit_match', sc.whole_unit_match,
        'component_match', sc.component_match, 'usage_match', sc.usage_match,
        'authoritative_relations', coalesce(sc.authoritative_relations, '[]'::jsonb),
        'evidence', sc.evidence
      )) as check_evidence,
      max(article.article_id) as official_expression_article_id,
      max(article.parent_article_id) as official_parent_article_id,
      max(article.article_count) as official_article_count
    from public.lexeme_processing_items i
    join selected_items selected on selected.id = i.id
    join public.lexeme_source_checks sc on sc.item_id = i.id
    left join lateral (
      select min(c.candidate_article_id::text) as article_id,
        (array_agg(c.parent_article_id::text
          order by (c.status = 'promoted') desc, c.parent_article_id::text))[1]
          as parent_article_id,
        count(distinct c.candidate_article_id::text)::integer as article_count
      from public.ordbokene_expression_candidates c
      join public.expression_catalog ec on ec.id = c.promoted_expression_id
      where ec.id = i.expression_id
        and lower(btrim(c.normalized_key)) = lower(btrim(ec.normalized_key))
        and upper(c.candidate_dictionary_code) = 'BM'
        and c.status in ('promoted', 'duplicate')
        and c.candidate_article_id is not null
        and c.parent_article_id is not null
    ) article on true
    where i.job_id = p_job_id and sc.status in ('done', 'partial')
    group by i.id, i.lexeme_id, i.expression_id,
      i.normalized_lemma, i.surface_form, i.match_type, i.pos
  ),

  verified_summary as (
    select ss.*,
      greatest(ss.check_best_rank,
        case when ss.official_article_count = 1 then 4 else 0 end) as best_rank,
      case when ss.official_article_count = 1 and
        coalesce(ss.check_sources, '') !~ '(^|\\+)Ordbokene(\\+|$)'
      then concat_ws('+', ss.check_sources, 'Ordbokene')
      else ss.check_sources end as source_verified,
      case when ss.official_article_count = 1 then
        ss.check_evidence || jsonb_build_object('Ordbokene', jsonb_build_object(
          'status', 'done', 'quality', 'structured_entry_match', 'found', true,
          'registered_entry', false, 'whole_unit_match', true,
          'component_match', false, 'usage_match', false,
          'article_id', ss.official_expression_article_id,
          'parent_article_id', ss.official_parent_article_id,
          'dictionary_code', 'BM',
          'evidence', jsonb_build_object(
            'original_quality', 'structured_entry_match',
            'article_id', ss.official_expression_article_id,
            'parent_article_id', ss.official_parent_article_id,
            'dictionary_code', 'BM',
            'evidence_label', 'Ordbokene verified expression sub-article'
          )))
      else ss.check_evidence end as verification_evidence
    from source_summary ss
  ),

  ranked_summary as (
    select
      ss.*,

      case
        when ss.source_verified like '%+%' and ss.best_rank >= 3 then 'multi_source'
        when ss.best_rank >= 4 then 'authoritative'
        when ss.best_rank = 3 then 'usage_verified'
        else 'candidate'
      end as new_verification_status,

      case
        when ss.best_rank = 5 then 'dictionary_entry'
        when ss.best_rank = 4 then 'sub_article'
        when ss.best_rank = 3 then 'sub_article'
        when ss.best_rank = 2 then 'component'
        else null
      end as new_verification_method,

      case ss.best_rank
        when 5 then 'dictionary_entry'
        when 4 then 'dictionary_match'
        when 3 then 'usage_evidence'
        when 2 then 'component_match'
        when 1 then 'ai_candidate'
        else 'ai_candidate'
      end as new_verification_tier,
      -- C-1206-03: every source answered completely (the 5 checks done / partial, no error, no fallback, no
      -- check_incomplete). A NEGATIVE decision (not found, weak evidence, part of speech not confirmed, family
      -- expression not verified) is taken only on a complete check; otherwise SOURCE_CHECK_INCOMPLETE below.
      coalesce((public.d10_item_check_state_v1(ss.item_id)->>'complete')::boolean, false) as checks_complete
    from verified_summary ss
  ),

  pos_evidence as materialized (
    select
      rs.item_id,
      case
        when coalesce((rs.verification_evidence->'Ordbokene'->>'registered_entry')::boolean, false)
          and rs.verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->>'dictionary_code' = 'bm'
        then nullif(rs.verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->>'pos', '')
      end as ordbokene_bm_pos,
      public.extract_pos_from_source_evidence(
        rs.verification_evidence, rs.normalized_lemma
      ) as extracted_pos
    from ranked_summary rs
    where rs.expression_id is null
      and rs.best_rank >= 4
      and rs.normalized_lemma is not null
  ),

  expression_candidates as (
    select distinct on (expression_id)
      *
    from ranked_summary
    where expression_id is not null
      and best_rank >= 3
      and exists (
        select 1 from public.expression_catalog ec
        where ec.id = ranked_summary.expression_id
      )
    order by expression_id, best_rank desc, item_id
  ),

  old_expression_rows as (
    select
      e.id,
      e.lemma,
      e.lexeme_id,
      e.root_lemma,
      e.verification_status,
      e.verification_method,
      e.verification_source,
      e.verification_method_version,
      e.verification_version,
      e.last_verification_run
    from public.expression_catalog e
    join expression_candidates ec
      on e.id = ec.expression_id
  ),

  expression_updates as (
    update public.expression_catalog e
    set
      source_verified = ec.source_verified,
      verification_status = ec.new_verification_status,
      verification_method = ec.new_verification_method,
      verification_source = coalesce(ec.source_verified, 'pipeline'),
      verification_method_version = 1,
      verification_version = 5,
      last_verification_run = v_run_id,
      source_checked_at = now(),
      verification_tier = ec.new_verification_tier,
      verification_evidence = ec.verification_evidence,
      updated_at = now()
    from expression_candidates ec
    where e.id = ec.expression_id
    returning e.id
  ),

  expression_change_log as (
    insert into public.lexicon_change_log (
      entity_type,
      entity_id,
      lemma,
      run_id,
      worker_name,
      job_id,
      change_type,
      change_source,
      old_values,
      new_values,
      changed_fields,
      verification_version,
      method_version,
      created_at
    )
    select
      'expression_catalog',
      old.id,
      old.lemma,
      v_run_id,
      'promote_verification_results_for_job',
      p_job_id::text,
      'verification',
      'sql_promotion_function',
      jsonb_build_object(
        'lexeme_id', old.lexeme_id,
        'root_lemma', old.root_lemma,
        'verification_status', old.verification_status,
        'verification_method', old.verification_method,
        'verification_source', old.verification_source,
        'verification_method_version', old.verification_method_version,
        'verification_version', old.verification_version,
        'last_verification_run', old.last_verification_run
      ),
      jsonb_build_object(
        'lexeme_id', old.lexeme_id,
        'root_lemma', old.root_lemma,
        'verification_status', ec.new_verification_status,
        'verification_method', ec.new_verification_method,
        'verification_source', coalesce(ec.source_verified, 'pipeline'),
        'verification_method_version', 1,
        'verification_version', 5,
        'last_verification_run', v_run_id
      ),
      array_remove(array[
        case when old.verification_status is distinct from ec.new_verification_status then 'verification_status' end,
        case when old.verification_method is distinct from ec.new_verification_method then 'verification_method' end,
        case when old.verification_source is distinct from coalesce(ec.source_verified, 'pipeline') then 'verification_source' end,
        case when old.verification_method_version is distinct from 1 then 'verification_method_version' end,
        case when old.verification_version is distinct from 5 then 'verification_version' end,
        case when old.last_verification_run is distinct from v_run_id then 'last_verification_run' end
      ], null),
      5,
      1,
      now()
    from old_expression_rows old
    join expression_candidates ec
      on old.id = ec.expression_id
    where array_length(array_remove(array[
        case when old.verification_status is distinct from ec.new_verification_status then 'verification_status' end,
        case when old.verification_method is distinct from ec.new_verification_method then 'verification_method' end,
        case when old.verification_source is distinct from coalesce(ec.source_verified, 'pipeline') then 'verification_source' end,
        case when old.verification_method_version is distinct from 1 then 'verification_method_version' end,
        case when old.verification_version is distinct from 5 then 'verification_version' end,
        case when old.last_verification_run is distinct from v_run_id then 'last_verification_run' end
      ], null), 1) > 0
    returning id
  ),

  family_unverified as materialized (
    -- D10 14.10.2026: family members whose expression is not verified.
    select rs.item_id, rs.best_rank, rs.checks_complete
    from ranked_summary rs
    where rs.expression_id is not null
      and rs.best_rank >= 3
      and rs.item_id in (
        select fu.item_id
        from public.d10_family_unverified_expression_items_v1(p_job_id) fu
      )
  ),

  expression_items as (
    update public.lexeme_processing_items i
    set
      status = 'done',
      current_stage = 'semantic_audit',
      result_summary =
        coalesce(i.result_summary, '{}'::jsonb)
        || jsonb_build_object(
          'promotion_status', 'expression_promoted',
          'expression_id', i.expression_id,
          'promotion_version', 'expression_promotion_v10_page_scoped',
          'verification_status', ec.new_verification_status,
          'verification_method', ec.new_verification_method,
          'verification_source', ec.source_verified
        ),
      updated_at = now()
    from expression_candidates ec
    where i.job_id = p_job_id
      and i.expression_id = ec.expression_id
      and i.id in (select id from selected_items)
      and exists (select 1 from ranked_summary own
        where own.item_id = i.id and own.best_rank >= 3)
      and not exists (select 1 from family_unverified fu
        where fu.item_id = i.id)
    returning i.id, i.expression_id
  ),

  inserted_expression_enrichment as (
    insert into public.expression_semantic_enrichment (
      expression_id,
      status,
      created_at,
      updated_at
    )
    select distinct
      ei.expression_id,
      'pending',
      now(),
      now()
    from expression_items ei
    where ei.expression_id is not null
    on conflict (expression_id) do update
    set
      status = 'pending',
      updated_at = now()
    returning id
  ),

  blocked_pos_occurrences as (
    select
      rs.item_id,
      rs.checks_complete,
      rs.pos as requested_pos,
      coalesce(pe.ordbokene_bm_pos, pe.extracted_pos) as authoritative_pos,
      case
        when coalesce((rs.verification_evidence->'Ordbokene'->>'registered_entry')::boolean, false)
          and rs.verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->>'dictionary_code' = 'bm'
          and pe.ordbokene_bm_pos is not null
          and pe.ordbokene_bm_pos <> rs.pos
          then 'CONFIRMED_ORDBOKENE_POS_CONFLICT'
        when coalesce((rs.verification_evidence->'NAOB'->>'registered_entry')::boolean, false)
          and pe.extracted_pos is distinct from rs.pos
          then 'CONFIRMED_ARTICLE_POS_CONFLICT'
        else 'AMBIGUOUS_POS_WITHOUT_ARTICLE'
      end as reason
    from ranked_summary rs
    join pos_evidence pe on pe.item_id = rs.item_id
    where rs.expression_id is null
      and rs.best_rank >= 4
      and rs.normalized_lemma is not null
      and nullif(rs.pos, '') is not null
      and (
        (
          coalesce((rs.verification_evidence->'Ordbokene'->>'registered_entry')::boolean, false)
          and rs.verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->>'dictionary_code' = 'bm'
          and pe.ordbokene_bm_pos is not null
          and pe.ordbokene_bm_pos <> rs.pos
        )
        or (
          coalesce((rs.verification_evidence->'NAOB'->>'registered_entry')::boolean, false)
          and pe.extracted_pos is not null
          and pe.extracted_pos <> rs.pos
        )
        or (
          exists (
            select 1 from job_pos_siblings sibling
            where sibling.item_id <> rs.item_id
              and sibling.normalized_lemma = lower(btrim(rs.normalized_lemma))
              and sibling.pos is distinct from rs.pos
          )
          and not coalesce((rs.verification_evidence->'Ordbokene'->>'registered_entry')::boolean, false)
          and not (
            coalesce((rs.verification_evidence->'NAOB'->>'registered_entry')::boolean, false)
            and pe.extracted_pos = rs.pos
          )
        )
      )
  ),

  token_occurrences as (
    select
      rs.*,
      coalesce(nullif(rs.pos, ''), pe.extracted_pos) as effective_pos,
      (nullif(rs.pos, '') is null and pe.extracted_pos is not null) as pos_from_evidence,
      public.d10_admission_decision_v1(
        rs.verification_evidence,
        rs.normalized_lemma,
        rs.surface_form,
        coalesce(nullif(rs.pos, ''), pe.extracted_pos),
        rs.match_type,
        rs.new_verification_tier
      ) as admission_decision
    from ranked_summary rs
    join pos_evidence pe on pe.item_id = rs.item_id
    where rs.expression_id is null
      and rs.best_rank >= 4
      and rs.normalized_lemma is not null
      and not exists (
        select 1 from blocked_pos_occurrences blocked
        where blocked.item_id = rs.item_id
      )
  ),

  admitted_token_occurrences as (
    select *
    from token_occurrences
    where (admission_decision ->> 'admit')::boolean = true
  ),

  rejected_token_occurrences as (
    select *
    from token_occurrences
    where coalesce((admission_decision ->> 'admit')::boolean, false) = false
  ),

  rejected_token_items as (
    update public.lexeme_processing_items i
    set
      status = 'done',
      current_stage = 'admission_gate',
      result_summary =
        coalesce(i.result_summary, '{}'::jsonb)
        || jsonb_build_object(
          'promotion_status', 'not_promoted',
          'admission_status', rto.admission_decision ->> 'status',
          'admission_reason', rto.admission_decision ->> 'reason',
          'admission_decision', rto.admission_decision,
          'promotion_version', 'verification_promotion_v9_change_log'
        ),
      updated_at = now()
    from rejected_token_occurrences rto
    where i.id = rto.item_id
      and rto.checks_complete
    returning i.id
  ),

  blocked_pos_items as (
    update public.lexeme_processing_items i
    set status = 'done',
        current_stage = 'admission_gate',
        result_summary = coalesce(i.result_summary, '{}'::jsonb)
          || jsonb_build_object(
            'promotion_status', 'not_promoted',
            'admission_status', 'pos_unverified',
            'admission_reason', blocked.reason,
            'requested_pos', blocked.requested_pos,
            'authoritative_pos', blocked.authoritative_pos,
            'promotion_version', 'verification_promotion_v10_pos_guard'
          ),
        updated_at = now()
    from blocked_pos_occurrences blocked
    where i.id = blocked.item_id
      and blocked.checks_complete
    returning i.id
  ),

  weak_evidence_items as (
    update public.lexeme_processing_items i
    set status = 'done',
        current_stage = 'admission_gate',
        result_summary = coalesce(i.result_summary, '{}'::jsonb)
          || jsonb_build_object(
            'promotion_status', 'not_promoted',
            'admission_status', case when rs.best_rank = 0 then 'not_found_anywhere'
              else 'weak_evidence_only' end,
            'admission_reason', 'NO_CONFIRMED_WHOLE_UNIT_REGISTRATION',
            'best_evidence_rank', rs.best_rank,
            'promotion_version', 'verification_promotion_v11_evidence_identity'
          ),
        updated_at = now()
    from ranked_summary rs
    where i.id = rs.item_id
      and rs.expression_id is null
      and rs.best_rank < 4
      and i.lexeme_id is null
      and rs.checks_complete
    returning i.id
  ),

  weak_evidence_expression_items as (
    update public.lexeme_processing_items i
    set status = 'done',
        current_stage = 'admission_gate',
        result_summary = coalesce(i.result_summary, '{}'::jsonb)
          || jsonb_build_object(
            'promotion_status', 'not_promoted',
            'admission_status', case when rs.best_rank = 0 then 'not_found_anywhere'
              else 'weak_evidence_only' end,
            'admission_reason', 'NO_CONFIRMED_WHOLE_UNIT_REGISTRATION',
            'best_evidence_rank', rs.best_rank,
            'promotion_version', 'verification_promotion_v12_expression_evidence_identity'
          ),
        updated_at = now()
    from ranked_summary rs
    where i.id = rs.item_id
      and rs.expression_id is not null
      and rs.best_rank < 3
      and rs.checks_complete
    returning i.id
  ),

  family_unverified_items as (
    update public.lexeme_processing_items i
    set status = 'done',
        current_stage = 'admission_gate',
        result_summary = coalesce(i.result_summary, '{}'::jsonb)
          || jsonb_build_object(
            'promotion_status', 'not_promoted',
            'admission_status', 'weak_evidence_only',
            'admission_reason', 'FAMILY_EXPRESSION_NOT_VERIFIED',
            'best_evidence_rank', fu.best_rank,
            'promotion_version', 'verification_promotion_v13_family_verified_only'
          ),
        updated_at = now()
    from family_unverified fu
    where i.id = fu.item_id
      and i.job_id = p_job_id
      and fu.checks_complete
    returning i.id
  ),

  -- C-1206-03 (decided 06.12.2026): a source that did not answer after its attempts is never "not in the source".
  -- Every item of the page that would get a negative decision on an incomplete check, and every item whose checks all
  -- failed (it never reaches source_summary), is closed as SOURCE_CHECK_INCOMPLETE: no refusal, the card is not touched,
  -- the unit goes to the problem list (private.d10_source_incomplete_units_v1, trigger) and is re-run from there.
  -- An item with a check still pending / retrying stays at source_checks for the next pass.
  incomplete_candidates as materialized (
    select rto.item_id from rejected_token_occurrences rto where not rto.checks_complete
    union
    select b.item_id from blocked_pos_occurrences b where not b.checks_complete
    union
    select rs.item_id from ranked_summary rs
    where not rs.checks_complete and rs.expression_id is null and rs.best_rank < 4 and rs.lexeme_id is null
    union
    select rs.item_id from ranked_summary rs
    where not rs.checks_complete and rs.expression_id is not null and rs.best_rank < 3
    union
    select fu.item_id from family_unverified fu where not fu.checks_complete
    union
    select s.id from selected_items s
    where not exists (select 1 from source_summary ss where ss.item_id = s.id)
      and exists (select 1 from public.lexeme_source_checks sc where sc.item_id = s.id)
  ),

  incomplete_items as (
    update public.lexeme_processing_items i
    set status = 'done',
        current_stage = 'admission_gate',
        result_summary = coalesce(i.result_summary, '{}'::jsonb)
          || jsonb_build_object(
            'promotion_status', 'not_promoted',
            'admission_status', 'check_incomplete',
            'admission_reason', 'SOURCE_CHECK_INCOMPLETE',
            'incomplete_sources', public.d10_item_check_state_v1(i.id)->'unfinished',
            'best_evidence_rank', (select rs.best_rank from ranked_summary rs where rs.item_id = i.id),
            'promotion_version', 'verification_promotion_v14_source_check_incomplete'
          ),
        updated_at = now()
    from incomplete_candidates ic
    where i.id = ic.item_id
      and i.job_id = p_job_id
      and i.current_stage = 'source_checks'
      and not exists (select 1 from public.lexeme_source_checks sc
        where sc.item_id = i.id and sc.status in ('pending', 'processing', 'retry_scheduled'))
    returning i.id
  ),

  promotion_token_occurrences as (
    select
      ato.*,
      public.d10_verified_ordbokene_promotion_lemma(
        ato.verification_evidence,
        ato.normalized_lemma,
        ato.effective_pos
      ) as promotion_lemma
    from admitted_token_occurrences ato
  ),

  unique_lemmas as (
    select distinct on (lower(promotion_lemma), effective_pos)
      promotion_lemma as normalized_lemma,
      surface_form,
      effective_pos as pos,
      pos_from_evidence,
      best_rank,
      source_verified,
      verification_evidence,
      new_verification_status,
      new_verification_tier
    from promotion_token_occurrences
    order by
      lower(promotion_lemma),
      effective_pos,
      best_rank desc,
      item_id
  ),

  inserted_lexemes as (
    insert into public.lexemes (
      lemma,
      pos,
      display_form,
      source,
      verification_status,
      verification_tier,
      source_verified,
      verification_evidence,
      verification_version,
      last_verification_run,
      created_at,
      updated_at
    )
    select
      ul.normalized_lemma,
      coalesce(nullif(ul.pos, ''), 'unknown'),
      coalesce(ul.surface_form, ul.normalized_lemma),
      'pipeline_promotion',
      ul.new_verification_status,
      ul.new_verification_tier,
      ul.source_verified,
      ul.verification_evidence,
      5,
      v_run_id,
      now(),
      now()
    from unique_lemmas ul
    where not exists (
      select 1
      from public.lexemes l
      where lower(l.lemma) = lower(ul.normalized_lemma)
        and l.pos = coalesce(nullif(ul.pos, ''), 'unknown')
    )
    returning id, lemma, pos
  ),

  all_matching_lexemes as (
    select l.id, l.lemma, l.pos
    from public.lexemes l
    join unique_lemmas ul
      on lower(l.lemma) = lower(ul.normalized_lemma)
      and l.pos = coalesce(nullif(ul.pos, ''), 'unknown')

    union

    select il.id, il.lemma, il.pos
    from inserted_lexemes il
  ),

  lexeme_matches as (
    -- D10 15.10.2026 (R9): one card per item - the card that owns the article
    -- of the item's Ordbøkene evidence, then the main card.
    select distinct on (ato.item_id)
      ato.item_id,
      aml.id as lexeme_id,
      ato.best_rank,
      ato.source_verified,
      ato.verification_evidence,
      ato.new_verification_status,
      ato.new_verification_tier,
      ato.pos_from_evidence
    from promotion_token_occurrences ato
    join all_matching_lexemes aml
      on lower(aml.lemma) = lower(ato.promotion_lemma)
      and aml.pos = coalesce(nullif(ato.effective_pos, ''), 'unknown')
    order by ato.item_id,
      -- D10 14.10.2026: an item added for a second card stays with that card
      public.d10_injected_card_rank_v1(ato.item_id, aml.id),
      public.d10_card_article_rank_v1(aml.id, ato.verification_evidence),
      public.d10_homograph_rank_v1(aml.id),
      aml.id
  ),

  lexeme_update_source as (
    select distinct on (lexeme_id)
      lexeme_id,
      best_rank,
      source_verified,
      verification_evidence,
      new_verification_status,
      new_verification_tier
    from lexeme_matches
    order by lexeme_id, best_rank desc
  ),

  updated_lexemes as (
    update public.lexemes l
    set
      source_verified = lus.source_verified,
      verification_status = lus.new_verification_status,
      verification_tier = lus.new_verification_tier,
      verification_evidence = lus.verification_evidence,
      verification_version = 5,
      last_verification_run = v_run_id,
      updated_at = now()
    from lexeme_update_source lus
    where l.id = lus.lexeme_id
    returning l.id
  ),

  updated_items as (
    update public.lexeme_processing_items i
    set
      lexeme_id = lm.lexeme_id,
      normalized_lemma = (
        select pto.promotion_lemma
        from promotion_token_occurrences pto
        where pto.item_id = lm.item_id
      ),
      status = 'done',
      current_stage = 'semantic_audit',
      result_summary =
        coalesce(i.result_summary, '{}'::jsonb)
        || jsonb_build_object(
          'promotion_status', 'promoted',
          'lexeme_id', lm.lexeme_id,
          'admission_status', 'allowed',
          'promotion_version', 'verification_promotion_v9_change_log',
          'verification_status', lm.new_verification_status,
          'verification_tier', lm.new_verification_tier,
          'identity_source', case
            when exists (
              select 1
              from promotion_token_occurrences pto
              where pto.item_id = lm.item_id
                and lower(pto.promotion_lemma) is distinct from lower(pto.normalized_lemma)
            ) then 'ordbokene_inflected_form'
            else 'input_lemma'
          end,
          'surface_form_preserved', i.surface_form,
          'pos_source', case
            when not lm.pos_from_evidence then 'resolve_surface_form'
            when lm.verification_evidence->'Ordbokene'->>'status' = 'done'
              and lm.verification_evidence->'Ordbokene'->>'found' = 'true'
              and lm.verification_evidence->'Ordbokene'->>'registered_entry' = 'true'
              and lower(btrim(lm.verification_evidence->'Ordbokene'->'evidence'->>'canonical_query')) = lower(btrim(i.normalized_lemma))
              and jsonb_typeof(lm.verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->'article_ids') = 'array'
              and lm.verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->'article_ids' <> '[]'::jsonb
              and lm.verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->>'dictionary_code' = 'bm'
              and lm.verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->>'pos' = public.extract_pos_from_source_evidence(lm.verification_evidence, i.normalized_lemma)
              then 'ordbokene_bm_evidence'
            else 'registered_naob_evidence' end
        ),
      updated_at = now()
    from lexeme_matches lm
    where i.id = lm.item_id
    returning i.id, i.lexeme_id
  ),

  inserted_semantic_enrichment as (
    insert into public.lexeme_semantic_enrichment (
      lexeme_id,
      status,
      created_at,
      updated_at
    )
    select distinct
      ui.lexeme_id,
      'pending',
      now(),
      now()
    from updated_items ui
    where ui.lexeme_id is not null
    on conflict (lexeme_id) do update
    set
      status = 'pending',
      updated_at = now()
    returning id
  )

  select
    (select count(*) from expression_items)
    +
    (select count(*) from updated_items)
    +
    (select count(*) from rejected_token_items)
    +
    (select count(*) from blocked_pos_items)
    +
    (select count(*) from weak_evidence_items)
    +
    (select count(*) from weak_evidence_expression_items)
    +
    (select count(*) from family_unverified_items)
    +
    (select count(*) from incomplete_items)
  into v_count;

  PERFORM public.d10_publish_job_expression_cards_v1(p_job_id,coalesce(v_item_ids,'{}'::uuid[]));
  return v_count;
end;
$function$;

-- ===== d10_fail_stalled_promotion_items_v1 (live text 06.12 + C-1206-03) =====
CREATE OR REPLACE FUNCTION public.d10_fail_stalled_promotion_items_v1(p_job_id uuid, p_limit integer DEFAULT 3)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_pending integer;
  v_marked integer;
  v_items jsonb;
BEGIN
  IF p_job_id IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 50 THEN
    RAISE EXCEPTION 'INVALID_STALLED_PROMOTION_REQUEST';
  END IF;

  -- Source checks still running: promotion is waiting, not stalled.
  SELECT count(*) INTO v_pending
  FROM public.lexeme_source_checks sc
  WHERE sc.job_id = p_job_id
    AND sc.status IN ('pending','processing','retry_scheduled');
  IF v_pending > 0 THEN
    RETURN jsonb_build_object('ok', true, 'marked', 0,
      'reason', 'source_checks_pending', 'pending_checks', v_pending, 'items', '[]'::jsonb);
  END IF;

  WITH stalled AS MATERIALIZED (
    SELECT i.id, i.normalized_lemma, i.surface_form, i.pos, i.match_type,
      (SELECT coalesce(jsonb_object_agg(latest.source, latest.status), '{}'::jsonb)
       FROM (
         SELECT DISTINCT ON (sc.source) sc.source, sc.status
         FROM public.lexeme_source_checks sc
         WHERE sc.item_id = i.id
         ORDER BY sc.source, sc.updated_at DESC
       ) latest) AS checks
    FROM public.lexeme_processing_items i
    WHERE i.job_id = p_job_id
      AND i.current_stage = 'source_checks'
    ORDER BY i.id
    LIMIT p_limit
  ), marked AS (
    UPDATE public.lexeme_processing_items i
    SET status = 'done',
        current_stage = 'admission_gate',
        last_error = CASE WHEN EXISTS (SELECT 1 FROM jsonb_each_text(s.checks) c WHERE c.value = 'failed')
          THEN 'SOURCE_CHECK_INCOMPLETE: a source did not answer after its attempts'
          ELSE 'promotion_failed: no promotable source evidence after all source checks finished' END,
        -- C-1206-03: a failed source check is never a decision about the unit: SOURCE_CHECK_INCOMPLETE (problem list,
        -- re-run), not promotion_failed
        result_summary = coalesce(i.result_summary, '{}'::jsonb) || CASE
          WHEN EXISTS (SELECT 1 FROM jsonb_each_text(s.checks) c WHERE c.value = 'failed') THEN jsonb_build_object(
            'promotion_status', 'not_promoted', 'admission_status', 'check_incomplete',
            'admission_reason', 'SOURCE_CHECK_INCOMPLETE', 'incomplete_sources', public.d10_item_check_state_v1(i.id)->'unfinished',
            'promotion_version', 'verification_promotion_v14_source_check_incomplete')
          ELSE '{}'::jsonb END || jsonb_build_object(
          'promotion_status', CASE WHEN EXISTS (SELECT 1 FROM jsonb_each_text(s.checks) c WHERE c.value = 'failed')
            THEN 'not_promoted' ELSE 'promotion_failed' END,
          'admission_status', CASE WHEN EXISTS (SELECT 1 FROM jsonb_each_text(s.checks) c WHERE c.value = 'failed')
            THEN 'check_incomplete' ELSE 'promotion_failed' END,
          'd10_promotion_failure', jsonb_build_object(
            'version', 'd10_job_continuity_v1',
            'reason', 'promotion_stalled',
            'source_checks', s.checks,
            'marked_at', clock_timestamp()))
    FROM stalled s
    WHERE i.id = s.id
      AND i.job_id = p_job_id
      AND i.current_stage = 'source_checks'
    RETURNING i.id, s.normalized_lemma, s.surface_form, s.pos, s.match_type, s.checks
  )
  SELECT count(*)::integer,
    coalesce(jsonb_agg(jsonb_build_object(
      'item_id', m.id, 'lemma', coalesce(m.normalized_lemma, m.surface_form),
      'pos', m.pos, 'match_type', m.match_type, 'source_checks', m.checks)
      ORDER BY m.id), '[]'::jsonb)
  INTO v_marked, v_items
  FROM marked m;

  RETURN jsonb_build_object('ok', true, 'marked', v_marked, 'items', v_items);
END;
$function$;

-- ===== get_job_problem_items_v1 (live text 06.12 + C-1206-03) =====
CREATE OR REPLACE FUNCTION public.get_job_problem_items_v1(p_job_id uuid)
 RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_owner uuid;
  v_ids uuid[];
  v_page uuid[];
  v_i integer;
BEGIN
  SELECT j.user_id INTO v_owner FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN RETURN; END IF;
  -- SQL Editor (session postgres), the service role, or the owner of the job
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role'
     AND v_owner IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'JOB_NOT_OWNED';
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS d10_jp_items(item_id uuid, lemma text, kind text, card uuid, stage text, summary jsonb) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS d10_jp_out(lemma text, kind text, reason text, detail text, lexeme_id uuid) ON COMMIT DROP;
  TRUNCATE d10_jp_items; TRUNCATE d10_jp_out;

  INSERT INTO d10_jp_items
  SELECT i.id, coalesce(e.lemma, l.lemma, i.normalized_lemma),
    CASE WHEN i.expression_id IS NOT NULL OR l.pos = 'expression' THEN 'expression' ELSE 'word' END,
    coalesce(i.lexeme_id, e.lexeme_id), i.current_stage, coalesce(i.result_summary, '{}'::jsonb)
  FROM public.lexeme_processing_items i
  LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
  LEFT JOIN public.lexemes l ON l.id = i.lexeme_id
  WHERE i.job_id = p_job_id;

  -- 1) stopped before the card became a learning card
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      WHEN it.summary->>'admission_status' = 'pos_unverified' OR it.summary->>'admission_reason' LIKE '%POS%' THEN 'pos_unconfirmed'
      WHEN it.summary->>'admission_status' = 'not_found_anywhere' THEN 'not_found'
      -- C-1206-03: a source did not answer after its attempts (never "not confirmed"); detail = the sources
      WHEN it.summary->>'admission_reason' = 'SOURCE_CHECK_INCOMPLETE' THEN 'check_incomplete'
      ELSE 'not_confirmed' END,
    CASE WHEN it.summary->>'admission_reason' = 'SOURCE_CHECK_INCOMPLETE'
           AND jsonb_typeof(it.summary->'incomplete_sources') = 'array'
           AND jsonb_array_length(it.summary->'incomplete_sources') > 0
         THEN 'SOURCE_CHECK_INCOMPLETE: ' || (SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(it.summary->'incomplete_sources') x)
         ELSE it.summary->>'admission_reason' END, it.card
  FROM d10_jp_items it WHERE it.stage = 'admission_gate';

  -- 1b) C-1113-18: an existing card linked by the grey path whose part of speech no dictionary confirms any more
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind, 'pos_unconfirmed', 'POS_NOT_CONFIRMED_BY_FRESH_SOURCES', it.card
  FROM d10_jp_items it
  WHERE it.stage <> 'admission_gate' AND (it.summary->>'card_pos_not_confirmed') = 'true';

  -- 1c) C-1113-21: existing card not found in any source (turned grey) / card left as it was because a source failed
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'card_not_found' ELSE 'check_incomplete' END,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'CARD_NOT_FOUND_IN_ANY_SOURCE'
         ELSE 'SOURCE_CHECK_INCOMPLETE_CARD_KEPT' END,
    coalesce(it.card, CASE WHEN coalesce(it.summary->>'card_lexeme_id', '') ~ '^[0-9a-f-]{36}$'
                           THEN (it.summary->>'card_lexeme_id')::uuid END)
  FROM d10_jp_items it
  WHERE ((it.summary->>'card_not_found_anywhere') = 'true' OR (it.summary->>'card_check_incomplete') = 'true')
    -- C-1206-03: already listed by 1) as check_incomplete
    AND NOT (it.stage = 'admission_gate' AND it.summary->>'admission_reason' = 'SOURCE_CHECK_INCOMPLETE');

  -- 1d) C-1113-22: R9 -> R8 (card hidden) / R8 -> R9 (card restored) in this job; R9 card whose article a guard
  -- now skips (card kept, for review)
  INSERT INTO d10_jp_out
  SELECT l.lemma, 'word',
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'r9_hidden' ELSE 'r9_restored' END,
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'R9_HIDDEN_SAME_FORMS_AS_MAIN_ARTICLE_' || k.article_id
         ELSE 'R9_RESTORED_OWN_FORMS_ARTICLE_' || k.article_id END,
    k.hidden_lexeme_id
  FROM private.d10_lexeme_merge_links_v1 k
  JOIN public.lexemes l ON l.id = k.hidden_lexeme_id
  WHERE (k.state = 'hidden' AND k.job_id = p_job_id) OR (k.state = 'restored' AND k.restored_job_id = p_job_id);
  INSERT INTO d10_jp_out
  SELECT ol.lemma, 'word', 'r9_review', 'R9_ARTICLE_SKIPPED_BY_GUARD_' || coalesce(d.evidence->>'reason', '') || '_' || d.article_id,
    ol.id
  FROM private.d10_homograph_article_decisions_v1 d
  JOIN private.authoritative_morphology_article_bindings_v2 ob ON ob.article_id = d.article_id AND ob.is_active
  JOIN public.lexemes ol ON ol.id = ob.lexeme_id AND coalesce(ol.homograph_key, '') <> ''
  JOIN public.lexemes m ON m.id = d.main_lexeme_id AND m.lemma = ol.lemma AND m.pos = ol.pos
  WHERE d.job_id = p_job_id AND d.decision = 'skipped';

  -- 2) enrichment steps that ended without a result
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      -- C-1117-08: the main sense could not be chosen because of an unknown / unclassified Ordbokene label
      WHEN s.last_error LIKE '%label_block%' THEN 'ordbokene_label_unclassified'
      -- C-1117-27: no justified main sense / a sense outside the card's basis; the detail says what the AI named
      WHEN s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS' THEN 'ai_main_sense_undetermined'
      -- C-1116-05: the review approved the translation, only the example part failed
      WHEN s.last_error LIKE '%AI_EXAMPLE_REVIEW_REJECTED%' AND s.last_error NOT LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_example_rejected'
      WHEN s.outcome_code = 'ai_review_rejected' THEN 'ai_rejected'
      WHEN s.last_error LIKE '%AI_EXAMPLE_HIGHLIGHTS_INVALID%' THEN 'ai_example_highlight'
      WHEN s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' THEN 'no_unique_article'
      WHEN s.last_error LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_rejected'
      ELSE 'enrichment_error' END,
    CASE WHEN nullif(rv.data#>>'{refusal,code}','') IS NOT NULL THEN
      jsonb_build_object('code',coalesce(rv.data->>'error',s.outcome_code),'refusal',rv.data->'refusal')::text
    ELSE
    s.chain || ': ' || coalesce(substring(s.last_error FROM '([A-Z][A-Z0-9_]{5,})'), s.outcome_code, s.status)
      -- C-1116-05: the reviewer's own words (C-1116-04 keeps them in the journal) instead of only the code
      || coalesce(' - ' || substring(s.last_error FROM 'review_reason\\\\?":\\s*\\\\?"([^"\\\\]{1,250})'), '')
      -- C-1117-08: the label(s) that stood in the way of the main sense ("code@sense")
      || coalesce(' [' || substring(s.last_error FROM 'label_block\\\\?":\\s*\\\\?"([^"\\\\]{1,250})') || ']', '')
      -- C-1117-27: what stood behind a main-sense refusal of the card (kept with its refusal, C-1117-25)
      || coalesce(' {' || diag.text || '}', '')
    END,
    it.card
  FROM private.d10_job_enrichment_item_state_v1 s
  JOIN d10_jp_items it ON it.item_id = s.item_id
  LEFT JOIN LATERAL (SELECT private.d10_ai_review_snapshot_v1(s.result_evidence,s.last_error) AS data) rv ON true
  LEFT JOIN LATERAL (
    SELECT concat_ws('; ',
        'named: ' || coalesce((SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(d.v -> 'proposed_sense_refs') x), '-'),
        'previous: ' || coalesce(d.v ->> 'previous_main_sense',
          (d.v -> 'previous_main_sense_skipped' ->> 'ref') || ' (not used: ' || (d.v -> 'previous_main_sense_skipped' ->> 'reason') || ')', '-'),
        'allowed: ' || coalesce((SELECT string_agg(a, ', ') FROM (SELECT a FROM jsonb_array_elements_text(d.v -> 'allowed_refs') a LIMIT 8) aa), '-'),
        'default: ' || coalesce(d.v ->> 'default_main_sense', '-')) AS text
    FROM (SELECT coalesce(rv.data->'sense_diagnostic',
      (SELECT r.detail#>'{review,sense_diagnostic}' FROM private.d10_ai_review_rejections_v1 r
        WHERE r.lexeme_id=it.card AND r.job_id=p_job_id)) AS v) d
    WHERE s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS'
  ) diag ON true
  WHERE s.job_id = p_job_id
    AND (s.status = 'failed' OR (s.status = 'no_data' AND (s.outcome_code = 'ai_review_rejected'
         OR s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' OR s.last_error LIKE '%AI_%')))
    -- C-1113-23: an AI rejection that a later step of this job made good (a translation written after the job
    -- started, e.g. by the completion auditor) is not a problem any more ("brenne av")
    -- C-1201-05: also an AI call cut by the caller timeout whose card got its translation later in this job
    AND NOT ((s.status = 'no_data' OR (s.status = 'failed' AND s.outcome_code = 'retryable_batch_error'
             AND s.chain IN ('authoritative_ai_fallback', 'expression_ai_fallback'))) AND EXISTS (
      SELECT 1 FROM public.lexeme_processing_items pi
      JOIN public.entity_translations t
        ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
        OR (pi.expression_id IS NULL AND pi.lexeme_id IS NOT NULL AND t.lexeme_id = pi.lexeme_id)
      WHERE pi.id = s.item_id
        AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)
        -- C-1201-06: a G7 "unconfirmed" mark of an old row made in this job is not a translation written in this job
        AND coalesce((t.enrichment_evidence -> 'g7_unconfirmed' ->> 'at')::timestamptz, '-infinity'::timestamptz)
            < (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)));

  -- 3) the learning cards of the job as the app shows them now
  SELECT array_agg(DISTINCT it.card) INTO v_ids FROM d10_jp_items it
  JOIN public.lexemes l ON l.id = it.card
  WHERE it.stage <> 'admission_gate' AND l.is_learning_lexeme AND coalesce(l.dictionary_status, 'active') = 'active';
  IF v_ids IS NOT NULL THEN
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_tr(lexeme_id uuid, language_code text) ON COMMIT DROP;
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_ex(lexeme_id uuid, n bigint, example_text text, translation_uk text) ON COMMIT DROP;
    TRUNCATE d10_jp_tr; TRUNCATE d10_jp_ex;
    FOR v_i IN 0 .. (cardinality(v_ids) - 1) / 50 LOOP
      v_page := v_ids[v_i * 50 + 1 : v_i * 50 + 50];
      INSERT INTO d10_jp_tr SELECT t.lexeme_id, t.language_code
        FROM public.get_canonical_lexeme_translations_v1(v_page) t WHERE nullif(btrim(t.translation), '') IS NOT NULL;
      INSERT INTO d10_jp_ex SELECT x.lexeme_id, x.n, x.example_text, x.translation_uk
        FROM public.get_canonical_lexeme_examples_v1(v_page)
          WITH ORDINALITY AS x(lexeme_id, expression_id, id, example_text, translation_uk, source, cefr_level, enrichment_evidence, n);
    END LOOP;
    -- C-1201-02: all eligible NB examples, not only the chosen primary example.
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_missing_examples(lexeme_id uuid,id uuid,example_text text,source text,sense_class text,is_reserve boolean) ON COMMIT DROP;
    TRUNCATE d10_jp_missing_examples;
    FOR v_i IN 0 .. (cardinality(v_ids)-1)/50 LOOP
      v_page:=v_ids[v_i*50+1:v_i*50+50];
      -- C-1201-02 v3: one sentence is one missing example, independently of source duplicates.
      WITH candidates AS MATERIALIZED (
        SELECT x.*,lower(regexp_replace(btrim(x.example_text),'\\s+',' ','g')) normalized_text
        FROM private.d10_card_example_candidates_v1(v_page) x
      )
      INSERT INTO d10_jp_missing_examples
      SELECT DISTINCT ON (x.lexeme_id,x.normalized_text)
        x.lexeme_id,x.id,x.example_text,x.source,x.sense_class,
        (EXISTS(SELECT 1 FROM candidates main WHERE main.lexeme_id=x.lexeme_id AND main.translated AND main.display_priority IN(0,1))) AS is_reserve
      FROM candidates x
      WHERE x.display_priority IS NOT NULL AND NOT x.translated
        AND NOT EXISTS(SELECT 1 FROM candidates accepted WHERE accepted.lexeme_id=x.lexeme_id
          AND accepted.translated AND accepted.display_priority IN (0,1)
          AND accepted.normalized_text=x.normalized_text)
      ORDER BY x.lexeme_id,x.normalized_text,
        CASE x.source WHEN 'lexin' THEN 0 WHEN 'ordbokene' THEN 1 ELSE 2 END,x.id;
    END LOOP;
    -- C-1201-03: one accepted main example makes extras reserves independently of attempted order; rejection evidence is retained.
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (x.lexeme_id) it.lemma,it.kind,'example_reserve',NULL,x.lexeme_id
    FROM d10_jp_missing_examples x JOIN d10_jp_items it ON it.card=x.lexeme_id
    WHERE x.is_reserve ORDER BY x.lexeme_id,it.item_id;
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (c.id, r.reason) coalesce(it.lemma, l.lemma), CASE WHEN l.pos = 'expression' THEN 'expression' ELSE 'word' END,
      r.reason, NULL, c.id
    FROM unnest(v_ids) AS c(id)
    JOIN public.lexemes l ON l.id = c.id
    LEFT JOIN d10_jp_items it ON it.card = c.id
    CROSS JOIN LATERAL (
      SELECT 'no_translation' AS reason WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'uk')
      UNION ALL SELECT 'no_translation_en' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'en')
      UNION ALL SELECT 'no_example' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_ex x WHERE x.lexeme_id = c.id AND nullif(btrim(x.example_text), '') IS NOT NULL)
      UNION ALL SELECT 'example_no_translation' WHERE EXISTS (
        SELECT 1 FROM d10_jp_missing_examples x WHERE x.lexeme_id=c.id AND NOT x.is_reserve)
    ) r;
  END IF;

  -- C-1201-02: promoted is not the same as published; never hide a missing expression card.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,'expression','expression_card_unpublished',
    'Confirmed expression has no active linked card',it.card
  FROM d10_jp_items it LEFT JOIN public.lexemes l ON l.id=it.card
  WHERE it.kind='expression' AND it.summary->>'promotion_status'='expression_promoted'
    AND (l.id IS NULL OR l.pos<>'expression' OR NOT l.is_learning_lexeme OR coalesce(l.dictionary_status,'active')<>'active');
  IF to_regclass('pg_temp.d10_jp_missing_examples') IS NOT NULL THEN
    UPDATE d10_jp_out o SET detail=jsonb_build_object('missing_count',x.n,'examples',x.examples,
      'status',CASE WHEN x.is_reserve THEN 'not_needed_primary_accepted' ELSE 'needs_review' END,
      'policy','one_translated_example')::text
    FROM (SELECT m.lexeme_id,m.is_reserve,count(*) n,jsonb_agg(jsonb_build_object('id',m.id,'example_nb',m.example_text,'source',m.source,'sense_class',m.sense_class,'rejection',(SELECT e.enrichment_evidence->'ai_translation_rejected' FROM public.entity_examples e WHERE e.id=m.id)) ORDER BY m.id) examples
      FROM d10_jp_missing_examples m GROUP BY m.lexeme_id,m.is_reserve) x
    WHERE o.reason=CASE WHEN x.is_reserve THEN 'example_reserve' ELSE 'example_no_translation' END AND o.lexeme_id=x.lexeme_id;
  END IF;

  -- C-1114-09: synonyms of stage 2 that were not processed in this job (parked for the next analysis) or that the
  -- resolver could not find
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_unfinished', c.verification_evidence->>'stage2_unfinished_reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.verification_evidence->>'stage2_unfinished' = p_job_id::text AND c.dispatch_status = 'awaiting_parent';
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_not_found', c.verification_evidence->'stage_a'->>'reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.source_job_id = p_job_id AND c.dispatch_status = 'not_dispatchable' AND c.stage1_status = 'needs_manual_review'
    AND c.verification_evidence ?| ARRAY['stage2_job', 'stage2_unfinished'];

  -- C-1117-03 (agreed 17.11.2026): the AI saw only part of the senses of a card (the list is limited for the request
  -- size) - not a silent cut: the card is listed with how many senses were shown of how many. Only translations
  -- written in this job (the review context keeps senses_truncated).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'senses_truncated',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'senses_truncated')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'senses_truncated'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);

  -- C-1117-07 (agreed 17.11.2026): an Ordbokene label unknown to the concept snapshot or not classified - the
  -- explanation is kept, the sense is not chosen automatically; listed so the snapshot can be completed. Only
  -- translations written in this job (the review context keeps ordbokene_labels_undecided).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'ordbokene_label_unclassified',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'ordbokene_labels_undecided')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'ordbokene_labels_undecided'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);


  -- C-1121-15 highlight_pending: approved text remains usable.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,it.kind,'highlight_pending',
    'Example and translation accepted; highlights await repair',
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id=it.item_id
  JOIN public.entity_examples e ON
    (pi.expression_id IS NOT NULL AND e.expression_id=pi.expression_id)
    OR (pi.expression_id IS NULL AND e.lexeme_id=it.card)
  WHERE e.enrichment_evidence#>>'{review,highlight_review,status}'='pending'
    AND e.enrichment_evidence#>>'{review,status}'='accepted'
    AND greatest(e.created_at,e.updated_at)>=(SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id=p_job_id);


  -- C-1123-30 pos_unconfirmed fold: one row per grey card whose part of speech is not confirmed; its consequences
  -- are listed in the detail instead of separate rows
  WITH gone AS (
    DELETE FROM d10_jp_out o
    WHERE o.lexeme_id IS NOT NULL
      AND EXISTS (SELECT 1 FROM d10_jp_out p WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = o.lexeme_id)
      AND (o.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
           OR (o.reason IN ('ai_rejected', 'no_unique_article', 'enrichment_error')
               AND coalesce(o.detail, '') ~ 'SELECTED_BM_ARTICLE_REQUIRED|POS_SCOPED_SOURCE_MISSING'))
    RETURNING o.lexeme_id, o.reason)
  UPDATE d10_jp_out p SET detail = coalesce(p.detail, '') || ' | also: ' || g.list
  FROM (SELECT gg.lexeme_id, string_agg(DISTINCT gg.reason, ', ' ORDER BY gg.reason) list FROM gone gg GROUP BY gg.lexeme_id) g
  WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = g.lexeme_id;

  -- C-1201-03: an explicit empty-answer refusal is the root; missing fields stay in its detail.
  WITH roots AS (
    SELECT DISTINCT o.lexeme_id FROM d10_jp_out o
    WHERE o.reason='ai_rejected' AND o.lexeme_id IS NOT NULL
      AND o.detail LIKE '{%'
      AND private.d10_report_json_v1(o.detail)->>'code'='AI_NO_TRANSLATION_RETURNED'
      AND nullif(private.d10_report_json_v1(o.detail)#>>'{refusal,code}','') IS NOT NULL
  ), missing AS (
    DELETE FROM d10_jp_out o USING roots r WHERE o.lexeme_id=r.lexeme_id
      AND o.reason IN('no_translation','no_translation_en','no_example') RETURNING o.lexeme_id,o.reason
  )
  UPDATE d10_jp_out o SET detail=(private.d10_report_json_v1(o.detail)||jsonb_build_object('missing_fields',m.fields))::text
  FROM (SELECT q.lexeme_id,jsonb_agg(DISTINCT q.reason) fields FROM missing q GROUP BY q.lexeme_id) m
  WHERE o.lexeme_id=m.lexeme_id AND o.reason='ai_rejected' AND o.detail LIKE '{%';

  -- C-1201-05 (decision 01.12): a reference card (training optional) without a Ukrainian translation is shown
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, 'word', 'no_translation', 'reference card: training optional, no Ukrainian translation', l.id
  FROM d10_jp_items it JOIN public.lexemes l ON l.id = it.card
  WHERE it.stage <> 'admission_gate' AND l.dictionary_exclusion_reason = 'function_word_pos_reference'
    AND coalesce(l.dictionary_status, 'active') = 'active'
    AND NOT EXISTS (SELECT 1 FROM public.entity_translations t WHERE t.lexeme_id = l.id AND t.language_code = 'uk'
                    AND nullif(btrim(t.translation), '') IS NOT NULL)
    AND NOT EXISTS (SELECT 1 FROM d10_jp_out o WHERE o.lexeme_id = l.id AND o.reason = 'no_translation');

  RETURN QUERY SELECT DISTINCT o.lemma, o.kind, o.reason, o.detail, o.lexeme_id FROM d10_jp_out o
    ORDER BY o.reason, o.lemma;
END;
$function$;

-- Check (read-only): the new functions and the trigger exist
SELECT 'd10_item_check_state_v1' AS object, to_regprocedure('public.d10_item_check_state_v1(uuid)') IS NOT NULL AS ok
UNION ALL SELECT 'd10_source_incomplete_units_v1', to_regprocedure('public.d10_source_incomplete_units_v1(integer,integer)') IS NOT NULL
UNION ALL SELECT 'trigger d10_source_incomplete_track_v1', EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'd10_source_incomplete_track_v1')
UNION ALL SELECT 'promotion v14 in promote function', pg_get_functiondef('public.promote_verification_results_for_job(uuid,integer)'::regprocedure) LIKE '%verification_promotion_v14_source_check_incomplete%';
