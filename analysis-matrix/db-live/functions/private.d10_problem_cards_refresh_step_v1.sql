-- live definition (pg_get_functiondef), overloads: 

-- args: p_batch integer, p_recent integer
CREATE OR REPLACE FUNCTION private.d10_problem_cards_refresh_step_v1(p_batch integer DEFAULT 300, p_recent integer DEFAULT 100)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cur record; v_recent uuid[]; v_cycle uuid[]; v_ids uuid[]; v_n integer; v_wrap boolean; v_report jsonb;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtextextended('d10_problem_cards_refresh_v1', 1111)) THEN
    RETURN jsonb_build_object('skipped', 'previous step still running');
  END IF;
  SELECT * INTO v_cur FROM private.d10_problem_cards_cursor_v1 WHERE singleton FOR UPDATE;

  -- cards touched by jobs since the last step (fresh problems first)
  SELECT coalesce(array_agg(c), '{}') INTO v_recent FROM (
    SELECT DISTINCT coalesce(i.lexeme_id, e.lexeme_id) AS c
    FROM public.lexeme_processing_items i
    LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
    WHERE i.updated_at > coalesce(v_cur.last_run_at, now() - interval '1 hour') - interval '1 minute'
      AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL
    LIMIT greatest(coalesce(p_recent, 100), 0)) q;

  -- next page of the whole base (id order, a new cycle after the last page)
  SELECT coalesce(array_agg(id ORDER BY id), '{}') INTO v_cycle FROM (
    SELECT l.id FROM public.lexemes l
    WHERE (v_cur.last_id IS NULL OR l.id > v_cur.last_id)
    ORDER BY l.id LIMIT greatest(coalesce(p_batch, 300), 1)) q;
  v_wrap := cardinality(v_cycle) < greatest(coalesce(p_batch, 300), 1);

  v_ids := ARRAY(SELECT DISTINCT x FROM unnest(v_recent || v_cycle) x);
  DELETE FROM private.d10_problem_cards_cache_v1 WHERE lexeme_id = ANY (v_ids);
  INSERT INTO private.d10_problem_cards_cache_v1 (lexeme_id, lemma, pos, display_form, homograph_key,
    missing_translation, missing_example, review_reason, legacy, deferred_by_policy, deferred_facets,
    synonym_status, synonym_checked_at, refreshed_at)
  SELECT c.lexeme_id, c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example,
    c.review_reason, c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at, now()
  FROM private.d10_problem_cards_chunk_v1(v_ids) c
  ON CONFLICT (lexeme_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;

  v_report := jsonb_build_object('recent', cardinality(v_recent), 'page', cardinality(v_cycle),
    'problems_written', v_n, 'cycle_finished', v_wrap, 'at', now());
  UPDATE private.d10_problem_cards_cursor_v1
  SET last_id = CASE WHEN v_wrap THEN NULL ELSE v_cycle[cardinality(v_cycle)] END,
      last_run_at = now(), cycles = cycles + CASE WHEN v_wrap THEN 1 ELSE 0 END, last_report = v_report
  WHERE singleton;
  RETURN v_report;
END
$function$
