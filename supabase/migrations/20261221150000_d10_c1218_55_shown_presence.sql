-- C-1218-55 (stage 1, B1-B5, 21.12.2026): one answer to "is there a translation" for the card and for the analysis.
-- 1) private.d10_card_display_rows_v1: a dictionary row the card does not show (Lexin English of another sense, C-1216-05) no
--    longer hides the AI row of that language by itself. The AI English is shown when it was approved with today's Ukrainian of
--    the card and names the same sense (sense_ref) as that Ukrainian; otherwise it stays hidden as before (dekorasjon, likefram:
--    no sense of their own -> hidden). No hidden dictionary row: unchanged.
-- 2) public.d10_card_shown_rows_v1 (new): the rows the card shows, every position, for ai-enrichment-worker (service_role only).
-- Tests: tests/sql/c1218-53-run.sh, supabase/functions/tests/c1218-53-*.test.mts. Rollback: scripts/d10/C-1218-55_rollback.sql
CREATE OR REPLACE FUNCTION private.d10_card_display_rows_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, language_code text, translation text, translation_id uuid, source text, entry_id text, display_rank integer)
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
      translation.enrichment_evidence #>> '{review,retained_language_conflict,entry_id}' as other_sense_entry,   -- C-1216-05
      -- C-1218-55 (B2): what an AI row was approved for - its sense, the review, the Ukrainian of the approved answer
      translation.enrichment_evidence ->> 'sense_ref' as ai_sense_ref,
      translation.enrichment_evidence #>> '{review,status}' as review_status,
      translation.enrichment_evidence #> '{review,approved_proposal,answer,translation_ua}' as answer_uk,
      translation.enrichment_evidence #> '{review,approved_proposal,answer,translation_en}' as answer_en,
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
      translation.enrichment_evidence #>> '{review,retained_language_conflict,entry_id}' as other_sense_entry,   -- C-1216-05
      translation.enrichment_evidence ->> 'sense_ref' as ai_sense_ref,
      translation.enrichment_evidence #>> '{review,status}' as review_status,
      translation.enrichment_evidence #> '{review,approved_proposal,answer,translation_ua}' as answer_uk,
      translation.enrichment_evidence #> '{review,approved_proposal,answer,translation_en}' as answer_en,
      translation.expression_id as cand_expression_id
    from public.expression_catalog expression
    join requested on requested.lexeme_id = expression.lexeme_id
    join public.entity_translations translation
      on translation.expression_id = expression.id
    where translation.lexeme_id is null
      and translation.language_code in ('uk', 'en')
      and translation.translation_type in ('primary', 'expression_primary')
      and nullif(btrim(translation.translation), '') is not null
  ), flagged as (
    -- C-1216-05 (decided 16.12.2026): the Ukrainian is made by AI for one sense (Lexin has none) - of the Lexin English only
    -- the entries proven to be of that sense are shown: not an entry the binding of the card did not accept, not one the
    -- review found to be of another sense. No binding yet: as before. The rows stay in the table.
    -- C-1218-55: the same rule as a column (hidden_other_sense), read by the AI rule below; an AI English counts as made for the
    -- card's sense when it was approved with today's Ukrainian of the card and names that Ukrainian's sense (confirmed_for_sense):
    -- the approved answer must hold this English and today's Ukrainian at the SAME position (one pair), not anywhere in the lists
    select all_candidates.*,
      (all_candidates.language_code = 'en' AND all_candidates.source = 'lexin'
        AND NOT EXISTS (select 1 from all_candidates uk where uk.lexeme_id = all_candidates.lexeme_id and uk.language_code = 'uk'
              and uk.source is distinct from 'ai_fallback')
        AND (EXISTS (select 1 from private.d10_lexin_english_binding_v1 b
               where b.entity_id = coalesce(all_candidates.cand_expression_id, all_candidates.lexeme_id)
                 and NOT (coalesce(all_candidates.source_entry_id::text, '') = ANY (b.accepted)))
          OR EXISTS (select 1 from all_candidates uk where uk.lexeme_id = all_candidates.lexeme_id and uk.language_code = 'uk'
               and uk.source = 'ai_fallback' and uk.translation_rank = 1 and uk.other_sense_entry = all_candidates.source_entry_id::text))) as hidden_other_sense,
      (all_candidates.language_code = 'en' AND all_candidates.source = 'ai_fallback' AND all_candidates.review_status = 'accepted'
        AND nullif(btrim(all_candidates.ai_sense_ref), '') IS NOT NULL
        AND EXISTS (select 1 from all_candidates uk where uk.lexeme_id = all_candidates.lexeme_id and uk.language_code = 'uk'
              and uk.source = 'ai_fallback' and uk.translation_rank = 1 and uk.review_status = 'accepted'
              and btrim(uk.ai_sense_ref) = btrim(all_candidates.ai_sense_ref)
              and jsonb_typeof(all_candidates.answer_uk) = 'array' and jsonb_typeof(all_candidates.answer_en) = 'array'
              and EXISTS (select 1 from jsonb_array_elements_text(all_candidates.answer_uk) with ordinality a(v, k)
                    join jsonb_array_elements_text(all_candidates.answer_en) with ordinality e(v, k) on e.k = a.k
                  where btrim(a.v) = uk.translation and btrim(e.v) = all_candidates.translation))) as confirmed_for_sense
    from all_candidates
  ), candidates as (
    -- D10 28.10.2026 (agreed): an AI translation is shown only while the
    -- entity has NO dictionary translation (Lexin / manual) in that language.
    -- An AI row made before Lexin found the word stays in the database, but
    -- it is no longer appended to the Lexin translations (komme: "come, to
    -- come"; bar IV: "хвоя, гілки та хмиз хвойних дерев"). The marker "≈"
    -- (get_lexeme_translation_approx_v1) already follows the same rule.
    -- C-1218-55 (B2): a dictionary row the card does not show (hidden_other_sense) no longer hides the AI row by itself: the AI
    -- English is shown when it was made for the card's sense (confirmed_for_sense); otherwise it stays hidden as before.
    select flagged.*
    from flagged
    where (flagged.source is distinct from 'ai_fallback'
      OR (NOT EXISTS(select 1 from flagged other
            where other.lexeme_id=flagged.lexeme_id and other.language_code=flagged.language_code
              and other.source is distinct from 'ai_fallback' and not other.hidden_other_sense)
          AND (flagged.confirmed_for_sense OR NOT EXISTS(select 1 from flagged other
            where other.lexeme_id=flagged.lexeme_id and other.language_code=flagged.language_code
              and other.source is distinct from 'ai_fallback' and other.hidden_other_sense))
          AND (flagged.current_expression OR NOT EXISTS(select 1 from flagged newer
            where newer.lexeme_id=flagged.lexeme_id and newer.language_code=flagged.language_code
              and newer.current_expression))))
      AND NOT flagged.hidden_other_sense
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
          case when article_winners.is_main then 0 else 1 end,   -- M407: of equal texts, the card's main entry stays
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
  -- M407 (C-1218-48): the rows the card shows, each with its id - the display and the basis read the same rows
  select limited.lexeme_id, limited.language_code, limited.translation, limited.id, limited.source::text,
    limited.source_entry_id::text, limited.display_rank::integer
  from limited;
$function$
;
REVOKE ALL ON FUNCTION private.d10_card_display_rows_v1(uuid[]) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.d10_card_shown_rows_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, language_code text, translation_id uuid, source text, entry_id text, display_rank integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- C-1218-55: what the card shows, every position - the analysis asks the same question as the screen
  SELECT r.lexeme_id, r.language_code, r.translation_id, r.source, r.entry_id, r.display_rank
  FROM private.d10_card_display_rows_v1(p_lexeme_ids) r
$function$
;
REVOKE ALL ON FUNCTION public.d10_card_shown_rows_v1(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_card_shown_rows_v1(uuid[]) TO service_role;
