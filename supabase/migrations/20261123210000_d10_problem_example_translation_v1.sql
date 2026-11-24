-- C-1123-15: problem list - examples without a Ukrainian translation (agreed 23.11).
-- Two new marks per card (own examples + examples of expressions that are this card, as missing_example):
--   no_translated_example  - the card has Norwegian examples, but none of them is translated.
--                            Enrichment is made for this (AI writes one translated example) -> normal problem list,
--                            re-run allowed. 670: 466 cards.
--   untranslated_sentences - the card has a translated example, but some other sentence (case/spaces ignored) has
--                            no translated copy. Enrichment does not fix this yet (it stops at one translated
--                            example) -> separate read-only group until the source-example translation task. 670: 599.
-- No new cron job: the existing d10-problem-cards-refresh step computes the marks (chunk_v2 via apply_v1).
-- Old app functions d10_problem_cards_v4 / count_v3 keep their old list (cards that are problems only by the new
-- marks are hidden there). New: d10_problem_cards_v5(limit, offset, group) and d10_problem_cards_count_v4(group),
-- group 'main' (old problems + no_translated_example) or 'sentences' (only untranslated_sentences).
-- Nothing is deleted; chunk_v1 stays as it is (unused after this). The cache fills by the usual cycle.

-- 0. guard: refresh_step and refresh_job must already write through apply_v1 (C-1113 write_changed); else stop here
DO $guard$
BEGIN
  IF position('d10_problem_cards_apply_v1' IN pg_get_functiondef('private.d10_problem_cards_refresh_step_v1(integer,integer)'::regprocedure)) = 0
     OR position('d10_problem_cards_apply_v1' IN pg_get_functiondef('public.d10_problem_cards_refresh_job_v1(uuid)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'C-1123-15: refresh_step/refresh_job do not use d10_problem_cards_apply_v1 - nothing changed';
  END IF;
END
$guard$;

-- 1. cache columns
ALTER TABLE private.d10_problem_cards_cache_v1
  ADD COLUMN IF NOT EXISTS no_translated_example boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS untranslated_sentences boolean NOT NULL DEFAULT false;

-- 2. card calculation v2 = v1 + the two marks
CREATE OR REPLACE FUNCTION private.d10_problem_cards_chunk_v2(p_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, display_form text, homograph_key text, missing_translation boolean,
   missing_example boolean, review_reason text, legacy boolean, deferred_by_policy boolean, deferred_facets text[],
   synonym_status text, synonym_checked_at timestamp with time zone,
   no_translated_example boolean, untranslated_sentences boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
WITH learning AS MATERIALIZED (SELECT l.* FROM public.lexemes l
 WHERE l.id = ANY (p_ids) AND coalesce(l.dictionary_status, 'active') <> 'excluded'),
 translated AS MATERIALIZED (
 SELECT t.lexeme_id,bool_or(t.language_code='uk') uk,bool_or(t.language_code='en') en
 FROM public.get_canonical_lexeme_translations_v1((SELECT coalesce(array_agg(id),'{}'::uuid[]) FROM learning)) t
 WHERE nullif(btrim(t.translation),'') IS NOT NULL GROUP BY t.lexeme_id),
 ex AS MATERIALIZED (
 SELECT q.card_id, lower(btrim(regexp_replace(q.example_text,'[[:space:]]+',' ','g'))) norm,
   bool_or(coalesce(q.translation_uk,'') ~ '[[:alpha:]]') any_uk
 FROM (
   SELECT e.lexeme_id card_id, e.example_text, e.translation_uk
   FROM public.entity_examples e
   WHERE e.lexeme_id IN (SELECT id FROM learning) AND e.expression_id IS NULL AND e.language_code='nb'
     AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)'
   UNION ALL
   SELECT x.lexeme_id, e.example_text, e.translation_uk
   FROM public.entity_examples e JOIN public.expression_catalog x ON x.id = e.expression_id
   WHERE x.lexeme_id IN (SELECT id FROM learning) AND e.language_code='nb'
     AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)') q
 GROUP BY 1, 2),
 cards AS MATERIALIZED (
 SELECT l.*,NOT(coalesce(tr.uk,false) AND coalesce(tr.en,false)) missing_translation,
 NOT EXISTS(SELECT 1 FROM public.entity_examples e WHERE e.language_code='nb'
 AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)'
 AND ((e.lexeme_id=l.id AND e.expression_id IS NULL) OR EXISTS(
 SELECT 1 FROM public.expression_catalog x WHERE x.id=e.expression_id AND x.lexeme_id=l.id))) missing_example,
 coalesce(s.sentences,0) > 0 AND coalesce(s.ok_sentences,0) = 0 no_translated_example,
 coalesce(s.ok_sentences,0) > 0 AND coalesce(s.sentences,0) > coalesce(s.ok_sentences,0) untranslated_sentences
 FROM learning l LEFT JOIN translated tr ON tr.lexeme_id=l.id
 LEFT JOIN (SELECT card_id, count(*) sentences, count(*) FILTER (WHERE any_uk) ok_sentences FROM ex GROUP BY card_id) s
   ON s.card_id=l.id),
 base AS MATERIALIZED (
 SELECT c.id lexeme_id,c.lemma,c.pos,c.display_form,coalesce(c.homograph_key,'') homograph_key,
 c.missing_translation,c.missing_example,r.reason review_reason,coalesce(c.pos,'unknown')='unknown' legacy,
 d.lexeme_id IS NOT NULL deferred_by_policy,d.facets deferred_facets,
 c.no_translated_example,c.untranslated_sentences
 FROM cards c LEFT JOIN private.d10_ai_review_rejections_v1 r ON r.lexeme_id=c.id
 LEFT JOIN private.d10_deferred_enrichment_v1 d ON d.lexeme_id=c.id
 WHERE c.missing_translation OR c.missing_example OR d.lexeme_id IS NOT NULL
    OR c.no_translated_example OR c.untranslated_sentences),
 states AS MATERIALIZED (
  SELECT DISTINCT ON (card_id) card_id,state
  FROM (SELECT CASE WHEN s.entity_type='lexeme' THEN s.entity_id ELSE x.lexeme_id END card_id,
     public.d10_synonym_entity_status_v1(s.entity_type,s.entity_id) state
   FROM private.synonym_collection_state_v1 s
   LEFT JOIN public.expression_catalog x ON s.entity_type='expression' AND x.id=s.entity_id
   WHERE (s.entity_type='lexeme' AND s.entity_id = ANY (p_ids))
      OR (s.entity_type='expression' AND x.lexeme_id = ANY (p_ids))) q
  WHERE card_id IS NOT NULL ORDER BY card_id,CASE state->>'status' WHEN 'error' THEN 0 WHEN 'waiting' THEN 1 WHEN 'deferred' THEN 2 ELSE 3 END
 ), ids AS (
  SELECT b.lexeme_id id FROM base b UNION SELECT card_id FROM states WHERE state->>'status' IN ('error','waiting','deferred')
 )
 SELECT l.id,l.lemma,l.pos,l.display_form,coalesce(l.homograph_key,''),
  coalesce(b.missing_translation,false),coalesce(b.missing_example,false),b.review_reason,coalesce(b.legacy,false),
  coalesce(b.deferred_by_policy,false),b.deferred_facets,s.state->>'status',(s.state->>'checked_at')::timestamptz,
  coalesce(b.no_translated_example,false),coalesce(b.untranslated_sentences,false)
 FROM ids JOIN public.lexemes l ON l.id=ids.id LEFT JOIN base b ON b.lexeme_id=l.id LEFT JOIN states s ON s.card_id=l.id
 WHERE coalesce(l.dictionary_status, 'active') <> 'excluded'
$function$;
REVOKE ALL ON FUNCTION private.d10_problem_cards_chunk_v2(uuid[]) FROM PUBLIC, anon, authenticated;

-- 3. the cache writer uses chunk_v2 and writes the two marks (same "write only what changed" logic)
CREATE OR REPLACE FUNCTION private.d10_problem_cards_apply_v1(p_ids uuid[])
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private'
AS $fn$
DECLARE
  v_n integer := 0;
BEGIN
  IF p_ids IS NULL OR cardinality(p_ids) = 0 THEN RETURN 0; END IF;
  WITH n AS MATERIALIZED (
    SELECT * FROM private.d10_problem_cards_chunk_v2(p_ids)
  ), del AS (
    DELETE FROM private.d10_problem_cards_cache_v1 c
    WHERE c.lexeme_id = ANY (p_ids) AND NOT EXISTS (SELECT 1 FROM n WHERE n.lexeme_id = c.lexeme_id)
    RETURNING 1
  ), up AS (
    INSERT INTO private.d10_problem_cards_cache_v1 AS c (lexeme_id, lemma, pos, display_form, homograph_key,
      missing_translation, missing_example, review_reason, legacy, deferred_by_policy, deferred_facets,
      synonym_status, synonym_checked_at, no_translated_example, untranslated_sentences, refreshed_at)
    SELECT n.lexeme_id, n.lemma, n.pos, n.display_form, n.homograph_key, n.missing_translation, n.missing_example,
      n.review_reason, n.legacy, n.deferred_by_policy, n.deferred_facets, n.synonym_status, n.synonym_checked_at,
      n.no_translated_example, n.untranslated_sentences, now()
    FROM n
    ON CONFLICT (lexeme_id) DO UPDATE SET
      lemma = excluded.lemma, pos = excluded.pos, display_form = excluded.display_form,
      homograph_key = excluded.homograph_key, missing_translation = excluded.missing_translation,
      missing_example = excluded.missing_example, review_reason = excluded.review_reason, legacy = excluded.legacy,
      deferred_by_policy = excluded.deferred_by_policy, deferred_facets = excluded.deferred_facets,
      synonym_status = excluded.synonym_status, synonym_checked_at = excluded.synonym_checked_at,
      no_translated_example = excluded.no_translated_example, untranslated_sentences = excluded.untranslated_sentences,
      refreshed_at = excluded.refreshed_at
    WHERE (c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example, c.review_reason,
           c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at,
           c.no_translated_example, c.untranslated_sentences)
      IS DISTINCT FROM
          (excluded.lemma, excluded.pos, excluded.display_form, excluded.homograph_key, excluded.missing_translation,
           excluded.missing_example, excluded.review_reason, excluded.legacy, excluded.deferred_by_policy,
           excluded.deferred_facets, excluded.synonym_status, excluded.synonym_checked_at,
           excluded.no_translated_example, excluded.untranslated_sentences)
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM del) + (SELECT count(*) FROM up) INTO v_n;
  RETURN v_n;
END
$fn$;
REVOKE ALL ON FUNCTION private.d10_problem_cards_apply_v1(uuid[]) FROM PUBLIC;

-- 4. which cache rows belong to which list
CREATE OR REPLACE FUNCTION private.d10_problem_card_is_old_v1(c private.d10_problem_cards_cache_v1)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $f$
  SELECT c.missing_translation OR c.missing_example OR c.deferred_by_policy
      OR coalesce(c.synonym_status,'') IN ('error','waiting','deferred')
$f$;

-- 5. old app functions: same columns and order, old list only
CREATE OR REPLACE FUNCTION public.d10_problem_cards_v4(p_limit integer DEFAULT 300, p_offset integer DEFAULT 0)
RETURNS TABLE(lexeme_id uuid,lemma text,pos text,display_form text,homograph_key text,
 missing_translation boolean,missing_example boolean,review_reason text,legacy boolean,
 deferred_by_policy boolean,deferred_facets text[],synonym_status text,synonym_checked_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,private AS $f$
 SELECT c.lexeme_id, c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example,
        c.review_reason, c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at
 FROM private.d10_problem_cards_cache_v1 c
 WHERE private.d10_problem_card_is_old_v1(c)
 ORDER BY c.missing_translation DESC, (c.synonym_status = 'error') DESC NULLS LAST, c.lemma, c.lexeme_id
 LIMIT least(greatest(coalesce(p_limit, 300), 1), 1000) OFFSET greatest(coalesce(p_offset, 0), 0)
$f$;
CREATE OR REPLACE FUNCTION public.d10_problem_cards_count_v3() RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,private AS $f$
 SELECT count(*)::integer FROM private.d10_problem_cards_cache_v1 c WHERE private.d10_problem_card_is_old_v1(c)
$f$;

-- 6. new app functions with the group
CREATE OR REPLACE FUNCTION public.d10_problem_cards_v5(p_limit integer DEFAULT 300, p_offset integer DEFAULT 0,
  p_group text DEFAULT 'main')
RETURNS TABLE(lexeme_id uuid,lemma text,pos text,display_form text,homograph_key text,
 missing_translation boolean,missing_example boolean,review_reason text,legacy boolean,
 deferred_by_policy boolean,deferred_facets text[],synonym_status text,synonym_checked_at timestamptz,
 no_translated_example boolean,untranslated_sentences boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,private AS $f$
 SELECT c.lexeme_id, c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example,
        c.review_reason, c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at,
        c.no_translated_example, c.untranslated_sentences
 FROM private.d10_problem_cards_cache_v1 c
 WHERE CASE WHEN p_group = 'sentences'
            THEN c.untranslated_sentences AND NOT (private.d10_problem_card_is_old_v1(c) OR c.no_translated_example)
            ELSE private.d10_problem_card_is_old_v1(c) OR c.no_translated_example END
 ORDER BY c.missing_translation DESC, (c.synonym_status = 'error') DESC NULLS LAST, c.no_translated_example DESC,
          c.lemma, c.lexeme_id
 LIMIT least(greatest(coalesce(p_limit, 300), 1), 1000) OFFSET greatest(coalesce(p_offset, 0), 0)
$f$;
CREATE OR REPLACE FUNCTION public.d10_problem_cards_count_v4(p_group text DEFAULT 'main') RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,private AS $f$
 SELECT count(*)::integer FROM private.d10_problem_cards_cache_v1 c
 WHERE CASE WHEN p_group = 'sentences'
            THEN c.untranslated_sentences AND NOT (private.d10_problem_card_is_old_v1(c) OR c.no_translated_example)
            ELSE private.d10_problem_card_is_old_v1(c) OR c.no_translated_example END
$f$;
REVOKE ALL ON FUNCTION public.d10_problem_cards_v5(integer, integer, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_problem_cards_count_v4(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.d10_problem_cards_v5(integer, integer, text) TO anon, authenticated, service_role; -- same as v4
GRANT EXECUTE ON FUNCTION public.d10_problem_cards_count_v4(text) TO anon, authenticated, service_role; -- same as v4
