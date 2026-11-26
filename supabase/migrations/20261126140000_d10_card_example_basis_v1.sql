-- C-1123-48 (26.11.2026): one rule for "the card's sense" behind the shown example (external review 26.11, 1.1-1.3).
-- Three places decided independently which translation / sense the card's example belongs to:
--   a) get_canonical_lexeme_examples_v1 (the example the app shows) - basis = the shown translation's row;
--   b) ai-enrichment-worker pickCardTranslation (C-1123-35 anchor) - source / length / rank over ALL primary rows,
--      without the main sense and Lexin homographs the app uses -> an AI example could be anchored to another sense;
--   c) lexin-example-translation-worker and d10_prune_stale_ai_examples_v1 - ANY translated example counts, of any
--      Lexin entry / sense -> the main entry's example stayed untranslated, the card's own AI example was pruned.
-- And a defect of C-1123-33 (mine, 25.11): the shown example was chosen "translated first", LIMIT 1, and only then
-- an example of another sense was dropped (sense_rank < 2 after the LIMIT) -> a translated example of another sense
-- won, was dropped, and the card showed NO example although one of its own sense existed.
-- Now:
--   1) public.d10_card_translation_basis_v1(ids): per card and language the translation row the card shows (the same
--      rule as the examples' basis: the shown translation of get_canonical_lexeme_translations_v1, its row by source,
--      length, rank) with row id, source, Lexin entry and sense ref. One source for every caller.
--   2) the shown example: examples of another sense are dropped BEFORE choosing one; then the same order as before
--      (translated first, sense, source, accepted AI, newest). get_canonical_lexeme_examples_v1 keeps its signature
--      and calls private.d10_canonical_examples_v2.
--   3) prune: an old AI example is removed only when the card SHOWS another (non-AI) translated example.
--   (workers: ai-enrichment-worker anchors to the basis; lexin-example-translation-worker skips a card only when its
--    shown example is translated and translates only examples that can be shown - same commit.)
-- Guard: before switching, old and new example choice are compared on a sample of real cards: every card that had an
-- example keeps exactly the same one; only cards that had none may get one. Otherwise nothing is switched.
-- Rollback: the previous get_canonical_lexeme_examples_v1 / d10_prune_stale_ai_examples_v1 are in
-- 20261125170000 / 20261114110000 (re-run their CREATE statements).
SET lock_timeout = '5s';
BEGIN;

DO $guard$
BEGIN
  IF position('C-1123-33: a translated example first' IN pg_get_functiondef('public.get_canonical_lexeme_examples_v1(uuid[])'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'C-1123-48: get_canonical_lexeme_examples_v1 is not the C-1123-33 version - nothing changed';
  END IF;
END
$guard$;

-- 1) the card's translation basis -------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.d10_card_translation_basis_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, language_code text, translation_id uuid, value text, source text, entry_id text, sense_ref text)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $f$
  WITH shown AS MATERIALIZED (SELECT * FROM public.get_canonical_lexeme_translations_v1(p_lexeme_ids))
  SELECT scoped.id, b.language_code, b.id, b.value, b.source, b.entry_id, b.sense_ref
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids) AS u(id)) requested
  JOIN public.lexemes scoped ON scoped.id = requested.id
  CROSS JOIN (VALUES ('uk'), ('en')) lang(code)
  JOIN LATERAL (
    SELECT t.id, s.language_code::text, t.source::text, t.source_entry_id::text AS entry_id,
      coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)) AS value,
      coalesce(t.enrichment_evidence->>'sense_ref',t.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}') AS sense_ref
    FROM public.entity_translations t JOIN shown s ON s.lexeme_id=scoped.id AND s.language_code=t.language_code
    WHERE s.language_code = lang.code
      AND ((t.lexeme_id=scoped.id AND t.expression_id IS NULL)
      OR (t.lexeme_id IS NULL AND EXISTS(SELECT 1 FROM public.expression_catalog x WHERE x.id=t.expression_id AND x.lexeme_id=scoped.id)))
      AND t.translation_type IN ('primary','expression_primary')
      AND nullif(btrim(t.translation),'') IS NOT NULL
      AND (s.translation=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))
        OR left(s.translation,length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)))+2)=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))||', ')
    ORDER BY CASE t.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 WHEN 'ai_fallback' THEN 2 ELSE 9 END,
      length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))) DESC,t.translation_rank,t.id
    LIMIT 1
  ) b ON true
$f$;
REVOKE ALL ON FUNCTION public.d10_card_translation_basis_v1(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.d10_card_translation_basis_v1(uuid[]) TO authenticated, service_role;

-- 2) the shown example: another sense is dropped before the choice ------------------------------------------------
CREATE OR REPLACE FUNCTION private.d10_canonical_examples_v2(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $f$
  WITH basis_all AS MATERIALIZED (SELECT * FROM public.d10_card_translation_basis_v1(p_lexeme_ids))
  SELECT scoped.id::uuid,e.id::uuid,e.expression_id::uuid,e.language_code::text,e.example_text::text,e.translation_uk::text,e.source::text,e.enrichment_evidence::jsonb
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids) AS u(id)) requested
  JOIN public.lexemes scoped ON scoped.id=requested.id
  LEFT JOIN LATERAL (
    SELECT b.* FROM basis_all b WHERE b.lexeme_id = scoped.id
    ORDER BY CASE b.language_code WHEN 'uk' THEN 0 ELSE 1 END LIMIT 1
  ) basis ON true
  JOIN LATERAL (
    SELECT c.* FROM (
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
    ) c
    -- C-1123-48: another sense is never shown - and it is dropped BEFORE the choice (was after the LIMIT)
    WHERE c.sense_rank < 2
    ORDER BY CASE WHEN c.translation_uk ~ '[[:alpha:]]' AND c.translation_uk !~* '^[[:space:]]*(https?://|<)' THEN 0 ELSE 1 END,
      c.sense_rank,
      CASE c.source WHEN 'manual_verified' THEN -10 WHEN 'lexin' THEN 0 WHEN 'ai_fallback' THEN 10 ELSE 1 END,
      CASE WHEN c.source='ai_fallback' AND c.enrichment_evidence->'review'->>'status'='accepted' THEN 0 ELSE 1 END,
      c.updated_at DESC NULLS LAST,
      c.id
    LIMIT 1
  ) e ON true
  ORDER BY scoped.id,e.id
$f$;
REVOKE ALL ON FUNCTION private.d10_canonical_examples_v2(uuid[]) FROM PUBLIC, anon, authenticated;

-- guard: same example for every card that had one; only cards without one may get one
DO $cmp$
DECLARE v_ids uuid[]; v_lost integer; v_changed integer; v_new integer; v_n integer;
BEGIN
  SELECT coalesce(array_agg(q.id), '{}') INTO v_ids FROM (
    SELECT DISTINCT e.lexeme_id id FROM public.entity_examples e
    WHERE e.lexeme_id IS NOT NULL AND e.expression_id IS NULL AND e.language_code = 'nb'
    ORDER BY 1 LIMIT 200) q;
  v_ids := v_ids || ARRAY(SELECT DISTINCT x.lexeme_id FROM public.entity_examples e JOIN public.expression_catalog x ON x.id = e.expression_id
                          WHERE x.lexeme_id IS NOT NULL AND e.language_code = 'nb' AND NOT (x.lexeme_id = ANY (v_ids)) LIMIT 100);
  v_ids := v_ids[1:200];
  WITH o AS (SELECT * FROM public.get_canonical_lexeme_examples_v1(v_ids)),
       n AS (SELECT * FROM private.d10_canonical_examples_v2(v_ids))
  SELECT (SELECT count(*) FROM o WHERE NOT EXISTS (SELECT 1 FROM n WHERE n.lexeme_id = o.lexeme_id)),
         (SELECT count(*) FROM o JOIN n USING (lexeme_id) WHERE o.id IS DISTINCT FROM n.id),
         (SELECT count(*) FROM n WHERE NOT EXISTS (SELECT 1 FROM o WHERE o.lexeme_id = n.lexeme_id)),
         cardinality(v_ids)
  INTO v_lost, v_changed, v_new, v_n;
  IF v_lost > 0 OR v_changed > 0 THEN
    RAISE EXCEPTION 'C-1123-48: new example choice differs on % cards (lost %, changed %) of % - nothing switched',
      v_lost + v_changed, v_lost, v_changed, v_n;
  END IF;
  RAISE NOTICE 'C-1123-48: % sample cards - same example where one was shown; % cards get an example they did not show', v_n, v_new;
END
$cmp$;

CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_examples_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF p_lexeme_ids IS NULL OR cardinality(p_lexeme_ids)>200 OR array_position(p_lexeme_ids,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'EXAMPLE_RPC_EXPLICIT_IDS_REQUIRED';
  END IF;
  -- C-1123-48: the choice lives in private.d10_canonical_examples_v2 (basis = d10_card_translation_basis_v1;
  -- another sense dropped before the choice). C-1123-33: a translated example first, then sense, source, accepted AI.
  RETURN QUERY SELECT * FROM private.d10_canonical_examples_v2(p_lexeme_ids);
END;
$function$;

-- 3) prune: only when the card SHOWS another translated (non-AI) example -------------------------------------------
CREATE OR REPLACE FUNCTION public.d10_prune_stale_ai_examples_v1(p_lexeme_ids uuid[], p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_started timestamptz;
  v_n integer := 0;
BEGIN
  IF p_job_id IS NULL OR coalesce(cardinality(p_lexeme_ids), 0) = 0 THEN RAISE EXCEPTION 'INVALID_AI_EXAMPLE_PRUNE'; END IF;
  SELECT j.created_at INTO v_started FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF v_started IS NULL THEN RETURN jsonb_build_object('ok', true, 'deleted', 0, 'reason', 'job_not_found'); END IF;

  -- C-1123-48: "the card now has a translated example" = the example the card SHOWS is translated and not AI
  -- (was: any translated example, of any Lexin entry / sense - the card's own AI example could be removed while
  -- the translated one was of another sense and never shown)
  WITH shown AS MATERIALIZED (
    SELECT s.lexeme_id, s.id FROM private.d10_canonical_examples_v2(p_lexeme_ids[1:200]) s
    WHERE s.source <> 'ai_fallback' AND nullif(btrim(s.translation_uk), '') IS NOT NULL
  ), gone AS (
    DELETE FROM public.entity_examples e
    WHERE e.lexeme_id = ANY (p_lexeme_ids) AND e.expression_id IS NULL
      AND e.source = 'ai_fallback' AND e.language_code = 'nb'
      AND greatest(e.created_at, e.updated_at) < v_started
      AND EXISTS (SELECT 1 FROM shown s JOIN public.entity_examples f ON f.id = s.id
                  WHERE s.lexeme_id = e.lexeme_id AND greatest(f.created_at, f.updated_at) >= v_started)
    RETURNING e.*
  ), saved AS (
    INSERT INTO private.d10_ai_example_prune_backup_v1 (lexeme_id, job_id, row_data)
    SELECT g.lexeme_id, p_job_id, to_jsonb(g) FROM gone g
    RETURNING 1
  )
  SELECT count(*) INTO v_n FROM saved;
  RETURN jsonb_build_object('ok', true, 'deleted', v_n);
END;
$function$;

COMMIT;
