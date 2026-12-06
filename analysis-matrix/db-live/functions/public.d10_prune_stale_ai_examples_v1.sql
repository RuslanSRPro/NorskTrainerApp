-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[], p_job_id uuid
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
$function$
