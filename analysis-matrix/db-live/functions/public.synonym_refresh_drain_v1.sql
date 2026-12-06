-- live definition (pg_get_functiondef), overloads: 1

-- args: p_max integer
CREATE OR REPLACE FUNCTION public.synonym_refresh_drain_v1(p_max integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_synonym_queue_v2 (02.11.2026): background part of the synonym chain. One drain at a time.
-- Phase A: card changes -> for every affected candidate (same selection as before, in id order) the unchanged
--   loop body, each candidate in its own sub-transaction with NOWAIT / lock_timeout; a candidate that cannot be
--   locked keeps its cards queued for the next drain.
-- Phase B: lexemes.synonyms rebuild with the unchanged sync_lexeme_synonym_column, cards locked in id order with
--   SKIP LOCKED; a held card stays queued. Only queue rows read before processing are removed.
-- D10_background_queues_v1 (10.11.2026): a time budget of 20 s - phase A stops taking candidates (their cards stay
--   queued) and phase B stops rebuilding columns (the rest stays queued); phase B reads at most 2 x p_max cards.
DECLARE
  v_ids uuid[]; v_rows bigint[]; v_err text; v_cand uuid; v_failed uuid[] := '{}'; v_keep uuid[] := '{}';
  v_done_cand integer := 0; v_lex uuid[]; v_lrows bigint[]; v_locked uuid[]; v_synced integer := 0;
  v_prev_lt text := current_setting('lock_timeout');
  v_t0 timestamptz := clock_timestamp();
  v_budget constant interval := interval '20 seconds';
  v_x uuid; v_synced_ids uuid[] := '{}';
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtextextended('synonym_refresh_drain_v1', 0)) THEN
    RETURN jsonb_build_object('ok', true, 'busy', true);
  END IF;
  PERFORM set_config('lock_timeout', '2s', true);

  -- Phase A
  SELECT array_agg(p.entity_id ORDER BY p.entity_id) INTO v_ids
  FROM (SELECT q.entity_id FROM private.synonym_card_change_queue_v1 q
        GROUP BY q.entity_id ORDER BY min(q.id) LIMIT greatest(coalesce(p_max, 200), 1)) p;
  IF v_ids IS NOT NULL THEN
    SELECT array_agg(q.id) INTO v_rows FROM private.synonym_card_change_queue_v1 q WHERE q.entity_id = ANY(v_ids);
    FOR v_cand IN
      SELECT DISTINCT c.id FROM public.synonym_candidate_queue c WHERE c.source_active AND
       (c.source_entity_id = ANY(v_ids) OR EXISTS(SELECT 1 FROM public.synonym_pair_v1 p
        WHERE p.candidate_id = c.id AND p.target_entity_id = ANY(v_ids)))
      ORDER BY c.id
    LOOP
      IF clock_timestamp() - v_t0 > v_budget THEN
        v_failed := v_failed || v_cand;  -- not done in this run: its cards stay queued
        CONTINUE;
      END IF;
      BEGIN
        PERFORM private.synonym_card_change_apply_v1(v_cand);
        v_done_cand := v_done_cand + 1;
      EXCEPTION
        WHEN lock_not_available OR deadlock_detected THEN
          v_failed := v_failed || v_cand;
        WHEN OTHERS THEN
          v_failed := v_failed || v_cand;
          v_err := coalesce(v_err, left(SQLSTATE || ' ' || SQLERRM, 300));
      END;
    END LOOP;
    IF cardinality(v_failed) > 0 THEN
      SELECT coalesce(array_agg(DISTINCT x), '{}') INTO v_keep FROM (
        SELECT c.source_entity_id x FROM public.synonym_candidate_queue c WHERE c.id = ANY(v_failed)
        UNION SELECT p.target_entity_id FROM public.synonym_pair_v1 p WHERE p.candidate_id = ANY(v_failed)) z
      WHERE x = ANY(v_ids);
    END IF;
    DELETE FROM private.synonym_card_change_queue_v1 q
    WHERE q.id = ANY(v_rows) AND NOT (q.entity_id = ANY(v_keep));
  END IF;

  -- Phase B
  SELECT array_agg(p.lexeme_id ORDER BY p.lexeme_id) INTO v_lex
  FROM (SELECT q.lexeme_id FROM private.synonym_column_queue_v1 q
        GROUP BY q.lexeme_id ORDER BY min(q.id) LIMIT greatest(coalesce(p_max, 200), 1) * 2) p;
  IF v_lex IS NOT NULL THEN
    SELECT array_agg(q.id) INTO v_lrows FROM private.synonym_column_queue_v1 q WHERE q.lexeme_id = ANY(v_lex);
    SELECT array_agg(z.id ORDER BY z.id) INTO v_locked
    FROM (SELECT l.id FROM public.lexemes l WHERE l.id = ANY(v_lex) ORDER BY l.id FOR UPDATE SKIP LOCKED) z;
    IF v_locked IS NOT NULL THEN
      FOREACH v_x IN ARRAY v_locked LOOP
        EXIT WHEN clock_timestamp() - v_t0 > v_budget;
        PERFORM public.sync_lexeme_synonym_column(v_x);
        v_synced_ids := v_synced_ids || v_x;
      END LOOP;
      v_synced := cardinality(v_synced_ids);
    END IF;
    -- remove processed rows; cards that do not exist are dropped too; held or not yet rebuilt cards stay
    DELETE FROM private.synonym_column_queue_v1 q
    WHERE q.id = ANY(v_lrows)
      AND (q.lexeme_id = ANY(v_synced_ids)
           OR NOT EXISTS (SELECT 1 FROM public.lexemes l WHERE l.id = q.lexeme_id));
  END IF;

  PERFORM set_config('lock_timeout', v_prev_lt, true);
  RETURN jsonb_build_object('ok', true,
    'cards_processed', coalesce(cardinality(v_ids), 0), 'candidates_done', v_done_cand,
    'candidates_retry', cardinality(v_failed), 'first_error', v_err, 'synonym_columns_rebuilt', v_synced,
    'pending_cards', (SELECT count(DISTINCT entity_id) FROM private.synonym_card_change_queue_v1),
    'pending_columns', (SELECT count(DISTINCT lexeme_id) FROM private.synonym_column_queue_v1),
    'ms', round(extract(epoch FROM clock_timestamp() - v_t0)::numeric * 1000, 1));
END;
$function$
