-- Rollback of C-1216-02 / M318 (SQL part). The workers of C-1216-02 do not call these functions.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $check$
DECLARE r record; v text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.d10_problem_cards_chunk_v3', 'c45151a0c14154b4ae2d66d56d9f0158'),
    ('public.get_job_problem_items_v2', 'bcbaacfd57678368f7ca7df0050d7c37'),
    ('private.d10_problem_card_is_old_v1', '7476d3471e6bf4e20e68cf4e78deed09')) AS w(name, expected) LOOP
    SELECT md5(replace(p.prosrc, E'\r', '')) INTO v FROM pg_proc p JOIN pg_namespace s ON s.oid = p.pronamespace WHERE s.nspname || '.' || p.proname = r.name;
    IF v IS DISTINCT FROM r.expected THEN RAISE EXCEPTION 'C1216_02_NOT_THE_PATCHED_VERSION: % %', r.name, v; END IF;
  END LOOP;
END $check$;
CREATE OR REPLACE FUNCTION private.d10_problem_cards_chunk_v3(p_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, display_form text, homograph_key text, missing_translation boolean, missing_example boolean, review_reason text, legacy boolean, deferred_by_policy boolean, deferred_facets text[], synonym_status text, synonym_checked_at timestamp with time zone, no_translated_example boolean, untranslated_sentences boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $fn$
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
 coalesce(s.sentences,0) = 0 missing_example,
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
  -- C-1123-44: two index branches instead of one OR over the whole expression_catalog
  SELECT DISTINCT ON (card_id) card_id,state
  FROM (SELECT s.entity_id card_id, public.d10_synonym_entity_status_v1(s.entity_type,s.entity_id) state
   FROM private.synonym_collection_state_v1 s
   WHERE s.entity_type='lexeme' AND s.entity_id = ANY (p_ids)
   UNION ALL
   SELECT x.lexeme_id, public.d10_synonym_entity_status_v1(s.entity_type,s.entity_id)
   FROM public.expression_catalog x
   JOIN private.synonym_collection_state_v1 s ON s.entity_type='expression' AND s.entity_id=x.id
   WHERE x.lexeme_id = ANY (p_ids)) q
  WHERE card_id IS NOT NULL
  ORDER BY card_id,CASE state->>'status' WHEN 'error' THEN 0 WHEN 'waiting' THEN 1 WHEN 'deferred' THEN 2 ELSE 3 END,
   state->>'checked_at' DESC NULLS LAST
 ), ids AS (
  SELECT b.lexeme_id id FROM base b UNION SELECT card_id FROM states WHERE state->>'status' IN ('error','waiting','deferred')
 )
 SELECT l.id,l.lemma,l.pos,l.display_form,coalesce(l.homograph_key,''),
  coalesce(b.missing_translation,false),coalesce(b.missing_example,false),b.review_reason,coalesce(b.legacy,false),
  coalesce(b.deferred_by_policy,false),b.deferred_facets,s.state->>'status',(s.state->>'checked_at')::timestamptz,
  coalesce(b.no_translated_example,false),coalesce(b.untranslated_sentences,false)
 FROM ids JOIN public.lexemes l ON l.id=ids.id LEFT JOIN base b ON b.lexeme_id=l.id LEFT JOIN states s ON s.card_id=l.id
 WHERE coalesce(l.dictionary_status, 'active') <> 'excluded'
$fn$;
CREATE OR REPLACE FUNCTION public.get_job_problem_items_v2(p_job_id uuid)
RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid, is_final boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  WITH r AS MATERIALIZED (SELECT * FROM public.get_job_problem_items_v1(p_job_id)),
  parked AS MATERIALIZED (
    SELECT lower(btrim(c.target_text)) AS t, min(c.target_text) AS txt,
           CASE WHEN bool_or(c.target_kind = 'expression') THEN 'expression' ELSE 'word' END AS k,
           min(c.verification_evidence ->> 'stage2_unfinished_reason') AS why
    FROM public.synonym_candidate_queue c
    WHERE c.source_job_id = p_job_id AND c.dispatch_status = 'not_dispatchable'
      AND c.verification_evidence ? 'stage2_unfinished'
    GROUP BY 1),
  -- C-1201-12: items of a FINISHED job that never left source_checks (promotion did not run for them)
  stuck AS MATERIALIZED (
    SELECT i.normalized_lemma AS lem, CASE WHEN i.match_type = 'expression' THEN 'expression' ELSE 'word' END AS k
    FROM public.lexeme_processing_items i JOIN public.lexeme_processing_jobs jb ON jb.id = i.job_id
    WHERE i.job_id = p_job_id AND i.current_stage = 'source_checks'
      AND jb.status IN ('completed', 'needs_manual_review')),
  -- C-1201-12: a skipped orchestrator stage (or its light mode) of this job
  skipped AS MATERIALIZED (
    SELECT key AS k FROM public.pipeline_supervisor_state s, jsonb_object_keys(coalesce(s.enrichment_offsets, '{}'::jsonb)) key
    WHERE s.job_id = p_job_id AND key IN ('__d10_orchestrator_skipped_v2__', '__d10_orchestrator_light_v2__')
      AND s.enrichment_offsets ->> key = '1'),
  x AS (
    SELECT r.lemma, r.kind, r.reason, r.detail, r.lexeme_id FROM r
    WHERE NOT (r.reason IN ('synonym_not_found', 'synonym_unfinished')
               AND lower(btrim(r.lemma)) IN (SELECT parked.t FROM parked))
    UNION ALL
    SELECT parked.txt, parked.k, 'synonym_unfinished', parked.why, NULL::uuid FROM parked
    UNION ALL
    SELECT stuck.lem, stuck.k, 'not_processed', 'promotion_not_run', NULL::uuid FROM stuck
    UNION ALL
    SELECT '—', 'step', 'step_skipped', skipped.k, NULL::uuid FROM skipped),
  roots AS (
    SELECT DISTINCT x.lexeme_id AS card FROM x
    WHERE x.lexeme_id IS NOT NULL AND x.reason <> 'example_reserve' AND public.d10_problem_is_final_v1(x.reason, x.detail)
    UNION
    SELECT rr.lexeme_id FROM private.d10_ai_review_rejections_v1 rr
    WHERE rr.job_id = p_job_id AND public.d10_problem_is_final_v1(rr.reason, NULL))
  SELECT x.lemma, x.kind, x.reason, x.detail, x.lexeme_id,
         public.d10_problem_is_final_v1(x.reason, x.detail)
         OR (x.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
             AND coalesce(x.detail, '') NOT LIKE 'reference card:%'
             AND EXISTS (SELECT 1 FROM roots WHERE roots.card = x.lexeme_id))
  FROM x ORDER BY x.reason, x.lemma;
END $fn$;
CREATE OR REPLACE FUNCTION private.d10_problem_card_is_old_v1(c private.d10_problem_cards_cache_v1)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $fn$
  SELECT c.missing_translation OR c.missing_example OR c.deferred_by_policy
      OR coalesce(c.synonym_status,'') IN ('error','waiting','deferred')
$fn$;
DROP FUNCTION private.d10_english_conflict_v1(uuid[]);
COMMIT;
