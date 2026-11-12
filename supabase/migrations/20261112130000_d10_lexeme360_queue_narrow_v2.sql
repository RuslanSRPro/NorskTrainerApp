-- D10_lexeme360_queue_narrow_v2 (12.11.2026) = v1 + line endings ignored in the anchor check (v1 stopped: anchor
-- found 0 times because pasting turns LF into CRLF while this trigger is stored with LF; v1 changed nothing).
-- The marker in the patched functions stays D10_lexeme360_queue_narrow_v1.
-- D10_lexeme360_queue_narrow_v1 (12.11.2026, question 2 "load"): the 360 queue without the per-statement fan-out.
-- Found (477 / 479): lexeme360_refresh_queue_v1 144 633 inserts; test run "ta" alone 1 606 rows. On every change of an
-- expression the trigger queued the root AND the cards of ALL expressions of that root (gå: ~163 rows) - once per
-- statement, and expressions are written one by one, so 162 changes x 163 rows.
--   1. private.refresh_lexeme360_expression_update_batch_v1: queues only the roots and the changed cards.
--   2. public.lexeme360_refresh_drain_v1: a queued root brings its family members into the calculation (once per
--      drain run); a member a writer holds is queued for the next run. The calculation itself
--      (private.lexeme360_calc_v1) and "write only when the values changed" are unchanged.
-- The app reads the same fields (lexemes.lexeme360_*), nothing changes for the app.
-- Patched on the LIVE texts (rule Q4); every anchor must occur exactly once, otherwise nothing changes; a repeated
-- run does nothing. Rollback: the texts in analysis-matrix/db-live/functions (export of 12.11.2026).

DO $mig$
DECLARE
  v_def text;
  v_count integer;
BEGIN
  -- line endings: the live text may have CRLF or LF, and pasting this script may turn its LF into CRLF -> compare
  -- and replace without CR on both sides (the patched function is stored with LF; same code)
  v_def := replace(pg_get_functiondef('private.refresh_lexeme360_expression_update_batch_v1()'::regprocedure), E'\r', '');
  IF position('D10_lexeme360_queue_narrow_v1' IN v_def) > 0 THEN RAISE NOTICE 'refresh_lexeme360_expression_update_batch_v1: already patched';
  ELSE
    v_count := (length(v_def) - length(replace(v_def, replace($a0$    SELECT root_lexeme_id FROM affected_roots
    UNION
    SELECT unnest(v_changed_lexeme_ids)
    UNION
    SELECT expression.lexeme_id
    FROM affected_roots root
    JOIN private.lexeme360_expression_roots_v1 binding
      ON binding.root_lexeme_id = root.root_lexeme_id
    JOIN public.expression_catalog expression
      ON expression.id = binding.expression_id
    WHERE expression.lexeme_id IS NOT NULL
  ), 'expression_update');$a0$, E'\r', ''), ''))) / length(replace($a0$    SELECT root_lexeme_id FROM affected_roots
    UNION
    SELECT unnest(v_changed_lexeme_ids)
    UNION
    SELECT expression.lexeme_id
    FROM affected_roots root
    JOIN private.lexeme360_expression_roots_v1 binding
      ON binding.root_lexeme_id = root.root_lexeme_id
    JOIN public.expression_catalog expression
      ON expression.id = binding.expression_id
    WHERE expression.lexeme_id IS NOT NULL
  ), 'expression_update');$a0$, E'\r', ''));
    IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: refresh_lexeme360_expression_update_batch_v1 anchor 0 found % times, nothing changed', v_count; END IF;
    v_def := replace(v_def, replace($a0$    SELECT root_lexeme_id FROM affected_roots
    UNION
    SELECT unnest(v_changed_lexeme_ids)
    UNION
    SELECT expression.lexeme_id
    FROM affected_roots root
    JOIN private.lexeme360_expression_roots_v1 binding
      ON binding.root_lexeme_id = root.root_lexeme_id
    JOIN public.expression_catalog expression
      ON expression.id = binding.expression_id
    WHERE expression.lexeme_id IS NOT NULL
  ), 'expression_update');$a0$, E'\r', ''), replace($n0$    SELECT root_lexeme_id FROM affected_roots
    UNION
    SELECT unnest(v_changed_lexeme_ids)
    -- D10_lexeme360_queue_narrow_v1 (12.11.2026): the cards of all expressions of these roots are no longer
    -- queued one by one; the drain brings them in when it calculates the root.
  ), 'expression_update');$n0$, E'\r', ''));
    EXECUTE v_def;
    RAISE NOTICE 'refresh_lexeme360_expression_update_batch_v1: patched';
  END IF;

  v_def := replace(pg_get_functiondef('public.lexeme360_refresh_drain_v1(integer)'::regprocedure), E'\r', '');
  IF position('D10_lexeme360_queue_narrow_v1' IN v_def) > 0 THEN RAISE NOTICE 'lexeme360_refresh_drain_v1: already patched';
  ELSE
    v_count := (length(v_def) - length(replace(v_def, replace($a0$    SELECT array_agg(q.id) INTO v_rows
    FROM private.lexeme360_refresh_queue_v1 q WHERE q.lexeme_id = ANY(v_ids);$a0$, E'\r', ''), ''))) / length(replace($a0$    SELECT array_agg(q.id) INTO v_rows
    FROM private.lexeme360_refresh_queue_v1 q WHERE q.lexeme_id = ANY(v_ids);$a0$, E'\r', ''));
    IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: lexeme360_refresh_drain_v1 anchor 0 found % times, nothing changed', v_count; END IF;
    v_count := (length(v_def) - length(replace(v_def, replace($a1$      v_skipped := ARRAY(SELECT unnest(v_need) EXCEPT SELECT unnest(coalesce(v_locked, '{}'::uuid[])));$a1$, E'\r', ''), ''))) / length(replace($a1$      v_skipped := ARRAY(SELECT unnest(v_need) EXCEPT SELECT unnest(coalesce(v_locked, '{}'::uuid[])));$a1$, E'\r', ''));
    IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: lexeme360_refresh_drain_v1 anchor 1 found % times, nothing changed', v_count; END IF;
    v_def := replace(v_def, replace($a0$    SELECT array_agg(q.id) INTO v_rows
    FROM private.lexeme360_refresh_queue_v1 q WHERE q.lexeme_id = ANY(v_ids);$a0$, E'\r', ''), replace($n0$    SELECT array_agg(q.id) INTO v_rows
    FROM private.lexeme360_refresh_queue_v1 q WHERE q.lexeme_id = ANY(v_ids);

    -- D10_lexeme360_queue_narrow_v1 (12.11.2026): a queued root brings its family members (cards of all
    -- expressions bound to it) into this calculation, once per drain run. Queue rows are removed only for the
    -- cards that were queued (v_rows); a member with its own queue row is calculated again later (safe).
    v_ids := ARRAY(SELECT DISTINCT q.x FROM (
      SELECT unnest(v_ids) AS x
      UNION
      SELECT expression.lexeme_id
      FROM private.lexeme360_expression_roots_v1 binding
      JOIN public.expression_catalog expression ON expression.id = binding.expression_id
      WHERE binding.root_lexeme_id = ANY(v_ids) AND expression.lexeme_id IS NOT NULL
    ) q LIMIT 2000);
    v_seen := v_seen || v_ids;$n0$, E'\r', ''));
    v_def := replace(v_def, replace($a1$      v_skipped := ARRAY(SELECT unnest(v_need) EXCEPT SELECT unnest(coalesce(v_locked, '{}'::uuid[])));$a1$, E'\r', ''), replace($n1$      v_skipped := ARRAY(SELECT unnest(v_need) EXCEPT SELECT unnest(coalesce(v_locked, '{}'::uuid[])));
      -- D10_lexeme360_queue_narrow_v1: a family member that a writer holds and that had no queue row of its own
      -- is queued for the next drain, so its change is never lost.
      PERFORM private.lexeme360_enqueue_v1(ARRAY(
        SELECT unnest(v_skipped)
        EXCEPT SELECT q.lexeme_id FROM private.lexeme360_refresh_queue_v1 q WHERE q.id = ANY(coalesce(v_rows, '{}'::bigint[]))
      ), 'drain_skipped_member');$n1$, E'\r', ''));
    EXECUTE v_def;
    RAISE NOTICE 'lexeme360_refresh_drain_v1: patched';
  END IF;
END
$mig$;

-- Report (the editor shows this last result)
SELECT 'trigger patched' AS check_name,
  (position('D10_lexeme360_queue_narrow_v1' IN pg_get_functiondef('private.refresh_lexeme360_expression_update_batch_v1()'::regprocedure)) > 0)::text AS result
UNION ALL
SELECT 'drain patched',
  (position('D10_lexeme360_queue_narrow_v1' IN pg_get_functiondef('public.lexeme360_refresh_drain_v1(integer)'::regprocedure)) > 0)::text;
