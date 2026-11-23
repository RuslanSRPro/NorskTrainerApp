SET lock_timeout='5s'; SET statement_timeout='15s';
DO $guard$ DECLARE d text; BEGIN SELECT replace(pg_get_functiondef(p.oid),chr(13),'') INTO STRICT d FROM pg_proc p WHERE p.pronamespace='public'::regnamespace AND p.proname='get_canonical_lexeme_examples_v1'; IF d=replace($new$CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_examples_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF p_lexeme_ids IS NULL OR cardinality(p_lexeme_ids)>200 OR array_position(p_lexeme_ids,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'EXAMPLE_RPC_EXPLICIT_IDS_REQUIRED';
  END IF;
  RETURN QUERY
  WITH shown AS MATERIALIZED (SELECT * FROM public.get_canonical_lexeme_translations_v1(p_lexeme_ids))
  SELECT scoped.id::uuid,e.id::uuid,e.expression_id::uuid,e.language_code::text,e.example_text::text,e.translation_uk::text,e.source::text,e.enrichment_evidence::jsonb
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids) AS u(id)) requested
  JOIN public.lexemes scoped ON scoped.id=requested.id
  LEFT JOIN LATERAL (
    SELECT t.source,t.source_entry_id::text AS entry_id,s.language_code,
      coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)) AS value,
      coalesce(t.enrichment_evidence->>'sense_ref',t.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}') AS sense_ref
    FROM public.entity_translations t JOIN shown s ON s.lexeme_id=scoped.id AND s.language_code=t.language_code
    WHERE ((t.lexeme_id=scoped.id AND t.expression_id IS NULL)
      OR (t.lexeme_id IS NULL AND EXISTS(SELECT 1 FROM public.expression_catalog x WHERE x.id=t.expression_id AND x.lexeme_id=scoped.id)))
      AND t.translation_type IN ('primary','expression_primary')
      AND nullif(btrim(t.translation),'') IS NOT NULL
      AND (s.translation=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))
        OR left(s.translation,length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)))+2)=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))||', ')
    ORDER BY CASE s.language_code WHEN 'uk' THEN 0 ELSE 1 END,
      CASE t.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 WHEN 'ai_fallback' THEN 2 ELSE 9 END,
      length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))) DESC,t.translation_rank,t.id
    LIMIT 1
  ) basis ON true
  JOIN LATERAL (
    SELECT candidate.*,
      CASE
        WHEN basis.source='lexin' AND basis.entry_id IS NOT NULL AND candidate.source='lexin'
          THEN CASE WHEN candidate.source_entry_id::text=basis.entry_id THEN 0 ELSE 2 END
        WHEN basis.sense_ref IS NOT NULL
          AND coalesce(candidate.enrichment_evidence->>'sense_ref',candidate.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}') IS NOT NULL
          AND (candidate.source<>'ai_fallback' OR candidate.enrichment_evidence->'review'->>'status'='accepted')
          THEN CASE WHEN coalesce(candidate.enrichment_evidence->>'sense_ref',candidate.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}')=basis.sense_ref THEN 0 ELSE 2 END
        WHEN candidate.source='ai_fallback' AND candidate.enrichment_evidence->'review'->>'status'='accepted'
          AND candidate.enrichment_evidence#>>ARRAY['review','approved_proposal','answer',CASE basis.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END,'0']=basis.value THEN 0
        ELSE 1
      END AS sense_rank
    FROM public.entity_examples candidate
    WHERE ((candidate.lexeme_id=scoped.id AND candidate.expression_id IS NULL)
      OR (candidate.expression_id IS NOT NULL AND candidate.lexeme_id IS NULL AND EXISTS(SELECT 1 FROM public.expression_catalog x WHERE x.id=candidate.expression_id AND x.lexeme_id=scoped.id)))
      AND candidate.language_code='nb' AND candidate.example_text ~ '[[:alpha:]]'
      AND candidate.example_text !~* '^[[:space:]]*(https?://|<)'
    ORDER BY sense_rank,
      CASE candidate.source WHEN 'manual_verified' THEN -10 WHEN 'lexin' THEN 0 WHEN 'ai_fallback' THEN 10 ELSE 1 END
      +CASE WHEN candidate.translation_uk ~ '[[:alpha:]]' AND candidate.translation_uk !~* '^[[:space:]]*(https?://|<)' THEN 0 ELSE 2 END,
      CASE WHEN candidate.source='ai_fallback' AND candidate.enrichment_evidence->'review'->>'status'='accepted' THEN 0 ELSE 1 END,
      candidate.id
    LIMIT 1
  ) e ON e.sense_rank<2
  ORDER BY scoped.id,e.id;
END;
$function$
$new$,chr(13),'') THEN RETURN; END IF; IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_examples_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF p_lexeme_ids IS NULL OR cardinality(p_lexeme_ids)>200 OR array_position(p_lexeme_ids,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'EXAMPLE_RPC_EXPLICIT_IDS_REQUIRED';
  END IF;
  RETURN QUERY
  SELECT scoped.id::uuid,e.id::uuid,e.expression_id::uuid,e.language_code::text,e.example_text::text,e.translation_uk::text,e.source::text,e.enrichment_evidence::jsonb
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids)AS u(id))AS requested
  JOIN public.lexemes AS scoped ON scoped.id=requested.id
  JOIN LATERAL (
    SELECT candidate.* FROM public.entity_examples AS candidate
    WHERE ((candidate.lexeme_id=scoped.id AND candidate.expression_id IS NULL)
      OR (candidate.expression_id IS NOT NULL AND candidate.lexeme_id IS NULL
        AND EXISTS (SELECT 1 FROM public.expression_catalog expression
          WHERE expression.id=candidate.expression_id AND expression.lexeme_id=scoped.id)))
      AND candidate.language_code='nb'
      AND candidate.example_text ~ '[[:alpha:]]'
      AND candidate.example_text !~* '^[[:space:]]*(https?://|<)'
    ORDER BY (CASE WHEN candidate.expression_id IS NOT NULL AND candidate.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2' AND candidate.enrichment_evidence->'review'->>'status'='accepted' THEN -100 WHEN candidate.source='ai_fallback' THEN 10 ELSE 0 END)
      +(CASE WHEN candidate.translation_uk ~ '[[:alpha:]]'
        AND candidate.translation_uk !~* '^[[:space:]]*(https?://|<)' THEN 0 ELSE 2 END), candidate.id
    LIMIT 1
  )AS e ON true
  ORDER BY scoped.id,e.id;
END;
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112219_FUNCTION_CHANGED'; END IF; INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('C112219:function:get_canonical_lexeme_examples_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING; EXECUTE $new$CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_examples_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF p_lexeme_ids IS NULL OR cardinality(p_lexeme_ids)>200 OR array_position(p_lexeme_ids,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'EXAMPLE_RPC_EXPLICIT_IDS_REQUIRED';
  END IF;
  RETURN QUERY
  WITH shown AS MATERIALIZED (SELECT * FROM public.get_canonical_lexeme_translations_v1(p_lexeme_ids))
  SELECT scoped.id::uuid,e.id::uuid,e.expression_id::uuid,e.language_code::text,e.example_text::text,e.translation_uk::text,e.source::text,e.enrichment_evidence::jsonb
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids) AS u(id)) requested
  JOIN public.lexemes scoped ON scoped.id=requested.id
  LEFT JOIN LATERAL (
    SELECT t.source,t.source_entry_id::text AS entry_id,s.language_code,
      coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)) AS value,
      coalesce(t.enrichment_evidence->>'sense_ref',t.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}') AS sense_ref
    FROM public.entity_translations t JOIN shown s ON s.lexeme_id=scoped.id AND s.language_code=t.language_code
    WHERE ((t.lexeme_id=scoped.id AND t.expression_id IS NULL)
      OR (t.lexeme_id IS NULL AND EXISTS(SELECT 1 FROM public.expression_catalog x WHERE x.id=t.expression_id AND x.lexeme_id=scoped.id)))
      AND t.translation_type IN ('primary','expression_primary')
      AND nullif(btrim(t.translation),'') IS NOT NULL
      AND (s.translation=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))
        OR left(s.translation,length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)))+2)=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))||', ')
    ORDER BY CASE s.language_code WHEN 'uk' THEN 0 ELSE 1 END,
      CASE t.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 WHEN 'ai_fallback' THEN 2 ELSE 9 END,
      length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))) DESC,t.translation_rank,t.id
    LIMIT 1
  ) basis ON true
  JOIN LATERAL (
    SELECT candidate.*,
      CASE
        WHEN basis.source='lexin' AND basis.entry_id IS NOT NULL AND candidate.source='lexin'
          THEN CASE WHEN candidate.source_entry_id::text=basis.entry_id THEN 0 ELSE 2 END
        WHEN basis.sense_ref IS NOT NULL
          AND coalesce(candidate.enrichment_evidence->>'sense_ref',candidate.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}') IS NOT NULL
          AND (candidate.source<>'ai_fallback' OR candidate.enrichment_evidence->'review'->>'status'='accepted')
          THEN CASE WHEN coalesce(candidate.enrichment_evidence->>'sense_ref',candidate.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}')=basis.sense_ref THEN 0 ELSE 2 END
        WHEN candidate.source='ai_fallback' AND candidate.enrichment_evidence->'review'->>'status'='accepted'
          AND candidate.enrichment_evidence#>>ARRAY['review','approved_proposal','answer',CASE basis.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END,'0']=basis.value THEN 0
        ELSE 1
      END AS sense_rank
    FROM public.entity_examples candidate
    WHERE ((candidate.lexeme_id=scoped.id AND candidate.expression_id IS NULL)
      OR (candidate.expression_id IS NOT NULL AND candidate.lexeme_id IS NULL AND EXISTS(SELECT 1 FROM public.expression_catalog x WHERE x.id=candidate.expression_id AND x.lexeme_id=scoped.id)))
      AND candidate.language_code='nb' AND candidate.example_text ~ '[[:alpha:]]'
      AND candidate.example_text !~* '^[[:space:]]*(https?://|<)'
    ORDER BY sense_rank,
      CASE candidate.source WHEN 'manual_verified' THEN -10 WHEN 'lexin' THEN 0 WHEN 'ai_fallback' THEN 10 ELSE 1 END
      +CASE WHEN candidate.translation_uk ~ '[[:alpha:]]' AND candidate.translation_uk !~* '^[[:space:]]*(https?://|<)' THEN 0 ELSE 2 END,
      CASE WHEN candidate.source='ai_fallback' AND candidate.enrichment_evidence->'review'->>'status'='accepted' THEN 0 ELSE 1 END,
      candidate.id
    LIMIT 1
  ) e ON e.sense_rank<2
  ORDER BY scoped.id,e.id;
END;
$function$
$new$; END $guard$;
DO $guard$ DECLARE d text; BEGIN SELECT replace(pg_get_functiondef(p.oid),chr(13),'') INTO STRICT d FROM pg_proc p WHERE p.pronamespace='public'::regnamespace AND p.proname='get_canonical_lexeme_translations_v1'; IF d=replace($new$CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_translations_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, language_code text, translation text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  with requested as (
    select distinct requested_id as lexeme_id
    from unnest(coalesce(p_lexeme_ids, '{}'::uuid[])) requested_id
    where requested_id is not null
  ), request_kind as (
    select
      requested.lexeme_id,
      exists (
        select 1
        from public.expression_catalog expression
        where expression.lexeme_id = requested.lexeme_id
      ) as is_expression
    from requested
  ), all_candidates as (
    select
      translation.lexeme_id,
      translation.language_code,
      coalesce(
        nullif(btrim(translation.canonical_translation), ''),
        btrim(translation.translation)
      ) as translation,
      translation.source,
      translation.source_entry_id,
      translation.entry_order,
      translation.sense_rank,
      translation.translation_rank,
      translation.id,
      (translation.expression_id IS NOT NULL AND translation.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2' AND translation.enrichment_evidence->'review'->>'status'='accepted') as current_expression,
      request_kind.is_expression,
      -- C-1117-18: Lexin homograph of the row's entry, and the expression a row belongs to (null for a word row)
      translation.source_homograph,
      null::uuid as cand_expression_id
    from public.entity_translations translation
    join request_kind on request_kind.lexeme_id = translation.lexeme_id
    where translation.expression_id is null
      and translation.language_code in ('uk', 'en')
      and translation.translation_type in ('primary', 'expression_primary')
      and nullif(btrim(translation.translation), '') is not null

    union all

    select
      expression.lexeme_id,
      translation.language_code,
      coalesce(
        nullif(btrim(translation.canonical_translation), ''),
        btrim(translation.translation)
      ) as translation,
      translation.source,
      translation.source_entry_id,
      translation.entry_order,
      translation.sense_rank,
      translation.translation_rank,
      translation.id,
      (translation.expression_id IS NOT NULL AND translation.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2' AND translation.enrichment_evidence->'review'->>'status'='accepted') as current_expression,
      true as is_expression,
      translation.source_homograph,
      translation.expression_id as cand_expression_id
    from public.expression_catalog expression
    join requested on requested.lexeme_id = expression.lexeme_id
    join public.entity_translations translation
      on translation.expression_id = expression.id
    where translation.lexeme_id is null
      and translation.language_code in ('uk', 'en')
      and translation.translation_type in ('primary', 'expression_primary')
      and nullif(btrim(translation.translation), '') is not null
  ), candidates as (
    -- D10 28.10.2026 (agreed): an AI translation is shown only while the
    -- entity has NO dictionary translation (Lexin / manual) in that language.
    -- An AI row made before Lexin found the word stays in the database, but
    -- it is no longer appended to the Lexin translations (komme: "come, to
    -- come"; bar IV: "хвоя, гілки та хмиз хвойних дерев"). The marker "≈"
    -- (get_lexeme_translation_approx_v1) already follows the same rule.
    select all_candidates.*
    from all_candidates
    where all_candidates.source is distinct from 'ai_fallback'
      OR (NOT EXISTS(select 1 from all_candidates other
            where other.lexeme_id=all_candidates.lexeme_id and other.language_code=all_candidates.language_code
              and other.source is distinct from 'ai_fallback')
          AND (all_candidates.current_expression OR NOT EXISTS(select 1 from all_candidates newer
            where newer.lexeme_id=all_candidates.lexeme_id and newer.language_code=all_candidates.language_code
              and newer.current_expression)))
  ), lexin_entries as (
    -- C-1117-18 (main sense of the card): the Lexin entries of each card with their order and homograph
    select c.lexeme_id, c.cand_expression_id, c.source_entry_id::text as entry_id,
      min(c.entry_order) as entry_order, max(c.source_homograph) as hom
    from candidates c
    where c.source = 'lexin' and c.source_entry_id is not null
    group by c.lexeme_id, c.cand_expression_id, c.source_entry_id::text
  ), lexin_first as (
    select distinct on (e.lexeme_id, e.cand_expression_id) e.lexeme_id, e.cand_expression_id, e.entry_id, e.hom
    from lexin_entries e
    order by e.lexeme_id, e.cand_expression_id, e.entry_order nulls last, e.entry_id
  ), lexin_pinned as (
    -- the pinned main entry (private.d10_card_main_sense_v1), when it is still one of the card's entries; its
    -- homograph is the one the worker decided (by the card's forms) - null = not decided, nothing is filtered
    select e.lexeme_id, e.cand_expression_id, e.entry_id, pin.homograph as hom
    from lexin_entries e
    join private.d10_card_main_sense_v1 pin
      on pin.source = 'lexin' and pin.main_ref = e.entry_id
     and ((e.cand_expression_id is null and pin.lexeme_id = e.lexeme_id)
          or (e.cand_expression_id is not null and pin.expression_id = e.cand_expression_id))
  ), lexin_main as (
    select f.lexeme_id, f.cand_expression_id, coalesce(p.entry_id, f.entry_id) as entry_id, p.hom as hom
    from lexin_first f
    left join lexin_pinned p on p.lexeme_id = f.lexeme_id and p.cand_expression_id is not distinct from f.cand_expression_id
  ), candidates_main as (
    -- the main entry first; entries of ANOTHER homograph (Lexin hom-N) are another word and are not shown
    select c.*, (c.source = 'lexin' and c.source_entry_id::text = m.entry_id) as is_main
    from candidates c
    left join lexin_main m on m.lexeme_id = c.lexeme_id and m.cand_expression_id is not distinct from c.cand_expression_id
    where not (c.source = 'lexin' and c.source_homograph is not null and m.hom is not null
               and c.source_homograph <> m.hom)
  ), article_ranked as (
    select
      candidates.*,
      row_number() over (
        partition by
          candidates.lexeme_id,
          candidates.language_code,
          candidates.source,
          coalesce(
            candidates.source_entry_id::text,
            case
              when candidates.source in ('ai_fallback', 'manual_verified')
                then candidates.source
              else candidates.id::text
            end
          )
        order by
          case when nullif(btrim(candidates.translation), '') is null then 1 else 0 end,
          coalesce(candidates.sense_rank, 999),
          coalesce(candidates.translation_rank, 999),
          candidates.id
      ) as article_rank
    from candidates_main candidates
  ), article_winners as (
    select *
    from article_ranked
    where article_rank = 1
  ), deduplicated as (
    select
      article_winners.*,
      row_number() over (
        partition by
          article_winners.lexeme_id,
          article_winners.language_code,
          lower(btrim(article_winners.translation))
        order by
          case lower(coalesce(article_winners.source, ''))
            when 'manual_verified' then 1
            when 'lexin' then 2
            when 'ai_fallback' then 3
            else 9
          end,
          coalesce(article_winners.entry_order, 999999),
          coalesce(article_winners.sense_rank, 999),
          coalesce(article_winners.translation_rank, 999),
          article_winners.id
      ) as duplicate_rank
    from article_winners
  ), display_ranked as (
    select
      deduplicated.*,
      row_number() over (
        partition by deduplicated.lexeme_id, deduplicated.language_code
        order by
          case lower(coalesce(deduplicated.source, ''))
            when 'manual_verified' then 1
            when 'lexin' then 2
            when 'ai_fallback' then 3
            else 9
          end,
          case when deduplicated.is_main then 0 else 1 end,   -- C-1117-18: the card's main sense first
          coalesce(deduplicated.entry_order, 999999),
          coalesce(deduplicated.sense_rank, 999),
          coalesce(deduplicated.translation_rank, 999),
          deduplicated.id
      ) as display_rank
    from deduplicated
    where deduplicated.duplicate_rank = 1
  ), limited as (
    select *
    from display_ranked
    where display_rank <= case
      when is_expression then 1
      when language_code = 'uk' then 3
      else 2
    end
  )
  select
    limited.lexeme_id,
    limited.language_code,
    string_agg(limited.translation, ', ' order by limited.display_rank) as translation
  from limited
  group by limited.lexeme_id, limited.language_code
  order by limited.lexeme_id, limited.language_code;
$function$
$new$,chr(13),'') THEN RETURN; END IF; IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_translations_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, language_code text, translation text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  with requested as (
    select distinct requested_id as lexeme_id
    from unnest(coalesce(p_lexeme_ids, '{}'::uuid[])) requested_id
    where requested_id is not null
  ), request_kind as (
    select
      requested.lexeme_id,
      exists (
        select 1
        from public.expression_catalog expression
        where expression.lexeme_id = requested.lexeme_id
      ) as is_expression
    from requested
  ), all_candidates as (
    select
      translation.lexeme_id,
      translation.language_code,
      coalesce(
        nullif(btrim(translation.canonical_translation), ''),
        btrim(translation.translation)
      ) as translation,
      translation.source,
      translation.source_entry_id,
      translation.entry_order,
      translation.sense_rank,
      translation.translation_rank,
      translation.id,
      (translation.expression_id IS NOT NULL AND translation.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2' AND translation.enrichment_evidence->'review'->>'status'='accepted') as current_expression,
      request_kind.is_expression,
      -- C-1117-18: Lexin homograph of the row's entry, and the expression a row belongs to (null for a word row)
      translation.source_homograph,
      null::uuid as cand_expression_id
    from public.entity_translations translation
    join request_kind on request_kind.lexeme_id = translation.lexeme_id
    where translation.expression_id is null
      and translation.language_code in ('uk', 'en')
      and translation.translation_type in ('primary', 'expression_primary')
      and nullif(btrim(translation.translation), '') is not null

    union all

    select
      expression.lexeme_id,
      translation.language_code,
      coalesce(
        nullif(btrim(translation.canonical_translation), ''),
        btrim(translation.translation)
      ) as translation,
      translation.source,
      translation.source_entry_id,
      translation.entry_order,
      translation.sense_rank,
      translation.translation_rank,
      translation.id,
      (translation.expression_id IS NOT NULL AND translation.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2' AND translation.enrichment_evidence->'review'->>'status'='accepted') as current_expression,
      true as is_expression,
      translation.source_homograph,
      translation.expression_id as cand_expression_id
    from public.expression_catalog expression
    join requested on requested.lexeme_id = expression.lexeme_id
    join public.entity_translations translation
      on translation.expression_id = expression.id
    where translation.lexeme_id is null
      and translation.language_code in ('uk', 'en')
      and translation.translation_type in ('primary', 'expression_primary')
      and nullif(btrim(translation.translation), '') is not null
  ), candidates as (
    -- D10 28.10.2026 (agreed): an AI translation is shown only while the
    -- entity has NO dictionary translation (Lexin / manual) in that language.
    -- An AI row made before Lexin found the word stays in the database, but
    -- it is no longer appended to the Lexin translations (komme: "come, to
    -- come"; bar IV: "хвоя, гілки та хмиз хвойних дерев"). The marker "≈"
    -- (get_lexeme_translation_approx_v1) already follows the same rule.
    select all_candidates.*
    from all_candidates
    where (all_candidates.current_expression OR NOT EXISTS (select 1 from all_candidates newer where newer.lexeme_id=all_candidates.lexeme_id and newer.language_code=all_candidates.language_code and newer.current_expression))
      AND (all_candidates.current_expression OR all_candidates.source is distinct from 'ai_fallback'
       or not exists (
         select 1
         from all_candidates other
         where other.lexeme_id = all_candidates.lexeme_id
           and other.language_code = all_candidates.language_code
           and other.source is distinct from 'ai_fallback'
       )
       )
  ), lexin_entries as (
    -- C-1117-18 (main sense of the card): the Lexin entries of each card with their order and homograph
    select c.lexeme_id, c.cand_expression_id, c.source_entry_id::text as entry_id,
      min(c.entry_order) as entry_order, max(c.source_homograph) as hom
    from candidates c
    where c.source = 'lexin' and c.source_entry_id is not null
    group by c.lexeme_id, c.cand_expression_id, c.source_entry_id::text
  ), lexin_first as (
    select distinct on (e.lexeme_id, e.cand_expression_id) e.lexeme_id, e.cand_expression_id, e.entry_id, e.hom
    from lexin_entries e
    order by e.lexeme_id, e.cand_expression_id, e.entry_order nulls last, e.entry_id
  ), lexin_pinned as (
    -- the pinned main entry (private.d10_card_main_sense_v1), when it is still one of the card's entries; its
    -- homograph is the one the worker decided (by the card's forms) - null = not decided, nothing is filtered
    select e.lexeme_id, e.cand_expression_id, e.entry_id, pin.homograph as hom
    from lexin_entries e
    join private.d10_card_main_sense_v1 pin
      on pin.source = 'lexin' and pin.main_ref = e.entry_id
     and ((e.cand_expression_id is null and pin.lexeme_id = e.lexeme_id)
          or (e.cand_expression_id is not null and pin.expression_id = e.cand_expression_id))
  ), lexin_main as (
    select f.lexeme_id, f.cand_expression_id, coalesce(p.entry_id, f.entry_id) as entry_id, p.hom as hom
    from lexin_first f
    left join lexin_pinned p on p.lexeme_id = f.lexeme_id and p.cand_expression_id is not distinct from f.cand_expression_id
  ), candidates_main as (
    -- the main entry first; entries of ANOTHER homograph (Lexin hom-N) are another word and are not shown
    select c.*, (c.source = 'lexin' and c.source_entry_id::text = m.entry_id) as is_main
    from candidates c
    left join lexin_main m on m.lexeme_id = c.lexeme_id and m.cand_expression_id is not distinct from c.cand_expression_id
    where not (c.source = 'lexin' and c.source_homograph is not null and m.hom is not null
               and c.source_homograph <> m.hom)
  ), article_ranked as (
    select
      candidates.*,
      row_number() over (
        partition by
          candidates.lexeme_id,
          candidates.language_code,
          candidates.source,
          coalesce(
            candidates.source_entry_id::text,
            case
              when candidates.source in ('ai_fallback', 'manual_verified')
                then candidates.source
              else candidates.id::text
            end
          )
        order by
          case when nullif(btrim(candidates.translation), '') is null then 1 else 0 end,
          coalesce(candidates.sense_rank, 999),
          coalesce(candidates.translation_rank, 999),
          candidates.id
      ) as article_rank
    from candidates_main candidates
  ), article_winners as (
    select *
    from article_ranked
    where article_rank = 1
  ), deduplicated as (
    select
      article_winners.*,
      row_number() over (
        partition by
          article_winners.lexeme_id,
          article_winners.language_code,
          lower(btrim(article_winners.translation))
        order by
          case lower(coalesce(article_winners.source, ''))
            when 'manual_verified' then 1
            when 'lexin' then 2
            when 'ai_fallback' then 3
            else 9
          end,
          coalesce(article_winners.entry_order, 999999),
          coalesce(article_winners.sense_rank, 999),
          coalesce(article_winners.translation_rank, 999),
          article_winners.id
      ) as duplicate_rank
    from article_winners
  ), display_ranked as (
    select
      deduplicated.*,
      row_number() over (
        partition by deduplicated.lexeme_id, deduplicated.language_code
        order by
          case lower(coalesce(deduplicated.source, ''))
            when 'manual_verified' then 1
            when 'lexin' then 2
            when 'ai_fallback' then 3
            else 9
          end,
          case when deduplicated.is_main then 0 else 1 end,   -- C-1117-18: the card's main sense first
          coalesce(deduplicated.entry_order, 999999),
          coalesce(deduplicated.sense_rank, 999),
          coalesce(deduplicated.translation_rank, 999),
          deduplicated.id
      ) as display_rank
    from deduplicated
    where deduplicated.duplicate_rank = 1
  ), limited as (
    select *
    from display_ranked
    where display_rank <= case
      when is_expression then 1
      when language_code = 'uk' then 3
      else 2
    end
  )
  select
    limited.lexeme_id,
    limited.language_code,
    string_agg(limited.translation, ', ' order by limited.display_rank) as translation
  from limited
  group by limited.lexeme_id, limited.language_code
  order by limited.lexeme_id, limited.language_code;
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112219_FUNCTION_CHANGED'; END IF; INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('C112219:function:get_canonical_lexeme_translations_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING; EXECUTE $new$CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_translations_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, language_code text, translation text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  with requested as (
    select distinct requested_id as lexeme_id
    from unnest(coalesce(p_lexeme_ids, '{}'::uuid[])) requested_id
    where requested_id is not null
  ), request_kind as (
    select
      requested.lexeme_id,
      exists (
        select 1
        from public.expression_catalog expression
        where expression.lexeme_id = requested.lexeme_id
      ) as is_expression
    from requested
  ), all_candidates as (
    select
      translation.lexeme_id,
      translation.language_code,
      coalesce(
        nullif(btrim(translation.canonical_translation), ''),
        btrim(translation.translation)
      ) as translation,
      translation.source,
      translation.source_entry_id,
      translation.entry_order,
      translation.sense_rank,
      translation.translation_rank,
      translation.id,
      (translation.expression_id IS NOT NULL AND translation.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2' AND translation.enrichment_evidence->'review'->>'status'='accepted') as current_expression,
      request_kind.is_expression,
      -- C-1117-18: Lexin homograph of the row's entry, and the expression a row belongs to (null for a word row)
      translation.source_homograph,
      null::uuid as cand_expression_id
    from public.entity_translations translation
    join request_kind on request_kind.lexeme_id = translation.lexeme_id
    where translation.expression_id is null
      and translation.language_code in ('uk', 'en')
      and translation.translation_type in ('primary', 'expression_primary')
      and nullif(btrim(translation.translation), '') is not null

    union all

    select
      expression.lexeme_id,
      translation.language_code,
      coalesce(
        nullif(btrim(translation.canonical_translation), ''),
        btrim(translation.translation)
      ) as translation,
      translation.source,
      translation.source_entry_id,
      translation.entry_order,
      translation.sense_rank,
      translation.translation_rank,
      translation.id,
      (translation.expression_id IS NOT NULL AND translation.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2' AND translation.enrichment_evidence->'review'->>'status'='accepted') as current_expression,
      true as is_expression,
      translation.source_homograph,
      translation.expression_id as cand_expression_id
    from public.expression_catalog expression
    join requested on requested.lexeme_id = expression.lexeme_id
    join public.entity_translations translation
      on translation.expression_id = expression.id
    where translation.lexeme_id is null
      and translation.language_code in ('uk', 'en')
      and translation.translation_type in ('primary', 'expression_primary')
      and nullif(btrim(translation.translation), '') is not null
  ), candidates as (
    -- D10 28.10.2026 (agreed): an AI translation is shown only while the
    -- entity has NO dictionary translation (Lexin / manual) in that language.
    -- An AI row made before Lexin found the word stays in the database, but
    -- it is no longer appended to the Lexin translations (komme: "come, to
    -- come"; bar IV: "хвоя, гілки та хмиз хвойних дерев"). The marker "≈"
    -- (get_lexeme_translation_approx_v1) already follows the same rule.
    select all_candidates.*
    from all_candidates
    where all_candidates.source is distinct from 'ai_fallback'
      OR (NOT EXISTS(select 1 from all_candidates other
            where other.lexeme_id=all_candidates.lexeme_id and other.language_code=all_candidates.language_code
              and other.source is distinct from 'ai_fallback')
          AND (all_candidates.current_expression OR NOT EXISTS(select 1 from all_candidates newer
            where newer.lexeme_id=all_candidates.lexeme_id and newer.language_code=all_candidates.language_code
              and newer.current_expression)))
  ), lexin_entries as (
    -- C-1117-18 (main sense of the card): the Lexin entries of each card with their order and homograph
    select c.lexeme_id, c.cand_expression_id, c.source_entry_id::text as entry_id,
      min(c.entry_order) as entry_order, max(c.source_homograph) as hom
    from candidates c
    where c.source = 'lexin' and c.source_entry_id is not null
    group by c.lexeme_id, c.cand_expression_id, c.source_entry_id::text
  ), lexin_first as (
    select distinct on (e.lexeme_id, e.cand_expression_id) e.lexeme_id, e.cand_expression_id, e.entry_id, e.hom
    from lexin_entries e
    order by e.lexeme_id, e.cand_expression_id, e.entry_order nulls last, e.entry_id
  ), lexin_pinned as (
    -- the pinned main entry (private.d10_card_main_sense_v1), when it is still one of the card's entries; its
    -- homograph is the one the worker decided (by the card's forms) - null = not decided, nothing is filtered
    select e.lexeme_id, e.cand_expression_id, e.entry_id, pin.homograph as hom
    from lexin_entries e
    join private.d10_card_main_sense_v1 pin
      on pin.source = 'lexin' and pin.main_ref = e.entry_id
     and ((e.cand_expression_id is null and pin.lexeme_id = e.lexeme_id)
          or (e.cand_expression_id is not null and pin.expression_id = e.cand_expression_id))
  ), lexin_main as (
    select f.lexeme_id, f.cand_expression_id, coalesce(p.entry_id, f.entry_id) as entry_id, p.hom as hom
    from lexin_first f
    left join lexin_pinned p on p.lexeme_id = f.lexeme_id and p.cand_expression_id is not distinct from f.cand_expression_id
  ), candidates_main as (
    -- the main entry first; entries of ANOTHER homograph (Lexin hom-N) are another word and are not shown
    select c.*, (c.source = 'lexin' and c.source_entry_id::text = m.entry_id) as is_main
    from candidates c
    left join lexin_main m on m.lexeme_id = c.lexeme_id and m.cand_expression_id is not distinct from c.cand_expression_id
    where not (c.source = 'lexin' and c.source_homograph is not null and m.hom is not null
               and c.source_homograph <> m.hom)
  ), article_ranked as (
    select
      candidates.*,
      row_number() over (
        partition by
          candidates.lexeme_id,
          candidates.language_code,
          candidates.source,
          coalesce(
            candidates.source_entry_id::text,
            case
              when candidates.source in ('ai_fallback', 'manual_verified')
                then candidates.source
              else candidates.id::text
            end
          )
        order by
          case when nullif(btrim(candidates.translation), '') is null then 1 else 0 end,
          coalesce(candidates.sense_rank, 999),
          coalesce(candidates.translation_rank, 999),
          candidates.id
      ) as article_rank
    from candidates_main candidates
  ), article_winners as (
    select *
    from article_ranked
    where article_rank = 1
  ), deduplicated as (
    select
      article_winners.*,
      row_number() over (
        partition by
          article_winners.lexeme_id,
          article_winners.language_code,
          lower(btrim(article_winners.translation))
        order by
          case lower(coalesce(article_winners.source, ''))
            when 'manual_verified' then 1
            when 'lexin' then 2
            when 'ai_fallback' then 3
            else 9
          end,
          coalesce(article_winners.entry_order, 999999),
          coalesce(article_winners.sense_rank, 999),
          coalesce(article_winners.translation_rank, 999),
          article_winners.id
      ) as duplicate_rank
    from article_winners
  ), display_ranked as (
    select
      deduplicated.*,
      row_number() over (
        partition by deduplicated.lexeme_id, deduplicated.language_code
        order by
          case lower(coalesce(deduplicated.source, ''))
            when 'manual_verified' then 1
            when 'lexin' then 2
            when 'ai_fallback' then 3
            else 9
          end,
          case when deduplicated.is_main then 0 else 1 end,   -- C-1117-18: the card's main sense first
          coalesce(deduplicated.entry_order, 999999),
          coalesce(deduplicated.sense_rank, 999),
          coalesce(deduplicated.translation_rank, 999),
          deduplicated.id
      ) as display_rank
    from deduplicated
    where deduplicated.duplicate_rank = 1
  ), limited as (
    select *
    from display_ranked
    where display_rank <= case
      when is_expression then 1
      when language_code = 'uk' then 3
      else 2
    end
  )
  select
    limited.lexeme_id,
    limited.language_code,
    string_agg(limited.translation, ', ' order by limited.display_rank) as translation
  from limited
  group by limited.lexeme_id, limited.language_code
  order by limited.lexeme_id, limited.language_code;
$function$
$new$; END $guard$;