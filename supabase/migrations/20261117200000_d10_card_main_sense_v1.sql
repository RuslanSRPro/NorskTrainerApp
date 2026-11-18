-- 20261117200000_d10_card_main_sense_v1.sql
-- C-1117-18 (agreed 17.11.2026, package "main sense of the card", part 1):
--   * entity_translations.source_homograph / source_polysemy: Lexin's hom-N / pol-N of the row's entry;
--   * private.d10_card_main_sense_v1: the pinned main sense of a card (Lexin: the first entry in Lexin's order with a
--     Ukrainian translation, kept while that entry is in Lexin's answer); public.d10_card_main_sense_pin_v1;
--   * get_canonical_lexeme_translations_v1: the main entry first, then the other entries in Lexin's order (up to 3 /
--     1 as before); when the worker decided which Lexin homograph (hom-N) the card is (by the card's forms), entries
--     of another homograph are not shown - they are another word. Undecided / not refreshed yet: shown as before.
-- Guard: stops if the live get_canonical_lexeme_translations_v1 is not the one of 20261108203500 (whitespace ignored).
BEGIN;

DO $guard$
DECLARE v_key text;
BEGIN
  SELECT md5(regexp_replace(p.prosrc, '\s+', '', 'g')) INTO v_key FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'get_canonical_lexeme_translations_v1';
  IF v_key IS DISTINCT FROM '87c2b19e3fe38b93d32cd00c134c42c1' THEN
    RAISE EXCEPTION 'BASE_CHANGED: get_canonical_lexeme_translations_v1 key %', v_key;
  END IF;
END
$guard$;

ALTER TABLE public.entity_translations
  ADD COLUMN IF NOT EXISTS source_homograph smallint,
  ADD COLUMN IF NOT EXISTS source_polysemy smallint;

CREATE TABLE IF NOT EXISTS private.d10_card_main_sense_v1 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lexeme_id uuid REFERENCES public.lexemes(id) ON DELETE CASCADE,
  expression_id uuid REFERENCES public.expression_catalog(id) ON DELETE CASCADE,
  source text NOT NULL,
  main_ref text NOT NULL,
  homograph smallint,
  reason text NOT NULL,
  history jsonb NOT NULL DEFAULT '[]'::jsonb,
  decided_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((lexeme_id IS NULL) <> (expression_id IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS d10_card_main_sense_v1_lexeme_idx ON private.d10_card_main_sense_v1 (lexeme_id, source) WHERE lexeme_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS d10_card_main_sense_v1_expression_idx ON private.d10_card_main_sense_v1 (expression_id, source) WHERE expression_id IS NOT NULL;
ALTER TABLE private.d10_card_main_sense_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_card_main_sense_v1 FROM PUBLIC;

-- pin the main sense: a pin is kept while its entry is still one of the card's current entries; otherwise (or with no
-- pin yet) the given entry is pinned (the old pin goes into history). A pin with reason 'confirmed' is kept too.
CREATE OR REPLACE FUNCTION public.d10_card_main_sense_pin_v1(p_lexeme_id uuid, p_expression_id uuid, p_source text,
  p_entry_id text, p_homograph integer, p_current_entry_ids text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE v private.d10_card_main_sense_v1;
BEGIN
  IF (p_lexeme_id IS NULL) = (p_expression_id IS NULL) OR nullif(btrim(p_source), '') IS NULL
     OR nullif(btrim(p_entry_id), '') IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_MAIN_SENSE_PIN');
  END IF;
  SELECT * INTO v FROM private.d10_card_main_sense_v1 m
  WHERE m.source = p_source AND ((p_lexeme_id IS NOT NULL AND m.lexeme_id = p_lexeme_id)
                              OR (p_expression_id IS NOT NULL AND m.expression_id = p_expression_id))
  FOR UPDATE;
  IF FOUND AND (v.reason = 'confirmed' OR v.main_ref = ANY (coalesce(p_current_entry_ids, '{}'::text[]))) THEN
    -- the homograph decision may become known later (null -> hom-N); a confirmed pin is never changed here
    IF v.reason <> 'confirmed' AND v.main_ref = p_entry_id AND v.homograph IS DISTINCT FROM p_homograph THEN
      UPDATE private.d10_card_main_sense_v1 SET homograph = p_homograph WHERE id = v.id;
    END IF;
    RETURN jsonb_build_object('ok', true, 'action', 'kept', 'main_ref', v.main_ref, 'reason', v.reason);
  END IF;
  IF FOUND THEN
    UPDATE private.d10_card_main_sense_v1 SET
      history = history || jsonb_build_array(jsonb_build_object('main_ref', main_ref, 'reason', reason, 'decided_at', decided_at)),
      main_ref = p_entry_id, homograph = p_homograph, reason = 'lexin_order_repinned', decided_at = now()
    WHERE id = v.id;
    RETURN jsonb_build_object('ok', true, 'action', 'repinned', 'main_ref', p_entry_id, 'previous', v.main_ref);
  END IF;
  INSERT INTO private.d10_card_main_sense_v1 (lexeme_id, expression_id, source, main_ref, homograph, reason)
  VALUES (p_lexeme_id, p_expression_id, p_source, p_entry_id, p_homograph,
          CASE WHEN p_source = 'lexin' THEN 'lexin_order' ELSE 'first_ordinary' END);
  RETURN jsonb_build_object('ok', true, 'action', 'pinned', 'main_ref', p_entry_id);
END $$;
REVOKE ALL ON FUNCTION public.d10_card_main_sense_pin_v1(uuid, uuid, text, text, integer, text[]) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_card_main_sense_pin_v1(uuid, uuid, text, text, integer, text[]) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON private.d10_card_main_sense_v1 FROM anon, authenticated';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_card_main_sense_pin_v1(uuid, uuid, text, text, integer, text[]) TO service_role';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_translations_v1(p_lexeme_ids uuid[])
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
$function$;

COMMIT;
