-- live definition (pg_get_functiondef), overloads: 1

-- args: p_max_lexemes integer
CREATE OR REPLACE FUNCTION public.lexeme360_refresh_drain_v1(p_max_lexemes integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_lexeme360_queue_v1 (02.11.2026): recompute queued cards. One drain at a time (advisory lock).
-- Never waits for a lock: cards are locked in id order with SKIP LOCKED; a card held by a writer stays
-- in the queue for the next drain. Only queue rows read before the calculation are removed, so a change
-- committed later is always recomputed by a later drain.
-- D10_background_queues_v1 (10.11.2026): the same steps, in chunks of 50 cards, and the drain stops taking new
-- chunks after 20 s (the rest waits for the next run) - one run no longer grows to minutes on a slow disk.
DECLARE
  v_chunk constant integer := 50;
  v_budget constant interval := interval '20 seconds';
  v_max integer := greatest(coalesce(p_max_lexemes, 500), 1);
  v_seen uuid[] := '{}';
  v_ids uuid[];
  v_rows bigint[];
  v_cid uuid[]; v_ready integer[]; v_cand integer[]; v_root text[];
  v_need uuid[]; v_locked uuid[]; v_skipped uuid[];
  v_n integer;
  v_processed integer := 0; v_updated integer := 0; v_skipped_n integer := 0; v_deleted integer := 0;
  v_chunks integer := 0;
  v_t0 timestamptz := clock_timestamp();
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtextextended('lexeme360_refresh_drain_v1', 0)) THEN
    RETURN jsonb_build_object('ok', true, 'busy', true,
      'pending', (SELECT count(DISTINCT q.lexeme_id) FROM private.lexeme360_refresh_queue_v1 q));
  END IF;

  LOOP
    EXIT WHEN v_processed >= v_max OR clock_timestamp() - v_t0 > v_budget;
    v_ids := NULL; v_rows := NULL; v_need := NULL; v_locked := NULL; v_skipped := NULL;
    v_cid := NULL; v_ready := NULL; v_cand := NULL; v_root := NULL;

    SELECT array_agg(p.lexeme_id ORDER BY p.lexeme_id) INTO v_ids
    FROM (SELECT q.lexeme_id FROM private.lexeme360_refresh_queue_v1 q
          WHERE NOT (q.lexeme_id = ANY(v_seen))
          GROUP BY q.lexeme_id ORDER BY min(q.id)
          LIMIT least(v_chunk, v_max - v_processed)) p;
    EXIT WHEN v_ids IS NULL;
    v_seen := v_seen || v_ids;
    v_chunks := v_chunks + 1;

    SELECT array_agg(q.id) INTO v_rows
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
    v_seen := v_seen || v_ids;

    SELECT array_agg(c.id ORDER BY c.id), array_agg(c.ready_count ORDER BY c.id),
           array_agg(c.candidate_count ORDER BY c.id), array_agg(c.display_root ORDER BY c.id)
    INTO v_cid, v_ready, v_cand, v_root
    FROM private.lexeme360_calc_v1(v_ids) c;

    SELECT array_agg(lexeme.id ORDER BY lexeme.id) INTO v_need
    FROM public.lexemes lexeme
    JOIN unnest(v_cid, v_ready, v_cand, v_root) AS calc(id, ready_count, candidate_count, display_root)
      ON calc.id = lexeme.id
    WHERE (lexeme.lexeme360_root_lemma, lexeme.lexeme360_ready_count,
           lexeme.lexeme360_candidate_count, lexeme.lexeme360_policy_version)
          IS DISTINCT FROM
          (calc.display_root, calc.ready_count, calc.candidate_count,
           'lexeme360-family/v2-root-identity'::text);

    IF v_need IS NOT NULL THEN
      SELECT array_agg(z.id ORDER BY z.id) INTO v_locked
      FROM (SELECT lexeme.id FROM public.lexemes lexeme
            WHERE lexeme.id = ANY(v_need)
            ORDER BY lexeme.id
            FOR UPDATE SKIP LOCKED) z;

      IF v_locked IS NOT NULL THEN
        UPDATE public.lexemes lexeme
        SET
          lexeme360_root_lemma = calc.display_root,
          lexeme360_ready_count = calc.ready_count,
          lexeme360_candidate_count = calc.candidate_count,
          lexeme360_policy_version = 'lexeme360-family/v2-root-identity',
          lexeme360_refreshed_at = clock_timestamp()
        FROM unnest(v_cid, v_ready, v_cand, v_root) AS calc(id, ready_count, candidate_count, display_root)
        WHERE lexeme.id = calc.id
          AND lexeme.id = ANY(v_locked)
          AND (lexeme.lexeme360_root_lemma, lexeme.lexeme360_ready_count,
               lexeme.lexeme360_candidate_count, lexeme.lexeme360_policy_version)
              IS DISTINCT FROM
              (calc.display_root, calc.ready_count, calc.candidate_count,
               'lexeme360-family/v2-root-identity'::text);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_updated := v_updated + v_n;
      END IF;

      v_skipped := ARRAY(SELECT unnest(v_need) EXCEPT SELECT unnest(coalesce(v_locked, '{}'::uuid[])));
      -- D10_lexeme360_queue_narrow_v1: a family member that a writer holds and that had no queue row of its own
      -- is queued for the next drain, so its change is never lost.
      PERFORM private.lexeme360_enqueue_v1(ARRAY(
        SELECT unnest(v_skipped)
        EXCEPT SELECT q.lexeme_id FROM private.lexeme360_refresh_queue_v1 q WHERE q.id = ANY(coalesce(v_rows, '{}'::bigint[]))
      ), 'drain_skipped_member');
    END IF;

    DELETE FROM private.lexeme360_refresh_queue_v1 q
    WHERE q.id = ANY(v_rows)
      AND NOT (q.lexeme_id = ANY(coalesce(v_skipped, '{}'::uuid[])));
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted + v_n;
    v_processed := v_processed + cardinality(v_ids);
    v_skipped_n := v_skipped_n + coalesce(cardinality(v_skipped), 0);
  END LOOP;

  RETURN jsonb_build_object(
    'ok', true,
    'processed', v_processed,
    'updated', v_updated,
    'skipped', v_skipped_n,
    'queue_rows_removed', v_deleted,
    'chunks', v_chunks,
    'pending', (SELECT count(DISTINCT q.lexeme_id) FROM private.lexeme360_refresh_queue_v1 q),
    'ms', round(extract(epoch FROM clock_timestamp() - v_t0)::numeric * 1000, 1));
END;
$function$
