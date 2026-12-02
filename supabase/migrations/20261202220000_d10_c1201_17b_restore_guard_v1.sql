-- 20261202220000_d10_c1201_17b_restore_guard_v1.sql  (C-1201-17b, 02.12.2026)
-- Review of b6dea29: the return-to-training step of C-1201-17 (inside private.d10_bind_orphan_expression_items_v1)
-- revived an old card even when the expression already had another card (its catalog row linked elsewhere): the old
-- card became trainable again beside the real one - a duplicate. Now such a card stays out of training.
-- Only the function changes (same signature, same public entry point, C-1201-12). Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION private.d10_bind_orphan_expression_items_v1(p_job_id uuid, p_item_ids uuid[])
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
DECLARE r record; v_id uuid; v_card uuid; v_n integer := 0;
BEGIN
  -- C-1201-17: a card hidden as "expression not confirmed" comes back when this page confirms the whole unit
  FOR r IN
    SELECT DISTINCT l.id, l.lemma
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.pos = 'expression' AND l.dictionary_exclusion_reason = 'c1201_17_expression_not_confirmed'
      AND public.d10_expression_lemma_identity_v1(l.lemma) = public.d10_expression_lemma_identity_v1(i.normalized_lemma)
    WHERE i.job_id = p_job_id AND i.id = ANY (coalesce(p_item_ids, '{}'::uuid[]))
      AND i.match_type = 'expression' AND i.current_stage = 'source_checks'
      AND EXISTS (SELECT 1 FROM public.lexeme_source_checks sc
        WHERE sc.item_id = i.id AND sc.status IN ('done', 'partial')
          AND ((sc.registered_entry = true AND sc.evidence ->> 'original_quality' IN ('registered_entry', 'structured_entry_match'))
            OR (sc.whole_unit_match = true AND sc.evidence ->> 'original_quality' = 'structured_entry_match')))
      -- C-1201-17b: never revive a duplicate - the expression already has a card (a catalog row of the same identity
      -- linked to another card, or another active card in training): the old card stays out of training
      AND NOT EXISTS (SELECT 1 FROM public.expression_catalog e
        WHERE e.lexeme_id IS NOT NULL AND e.lexeme_id <> l.id
          AND public.d10_expression_lemma_identity_v1(e.lemma) = public.d10_expression_lemma_identity_v1(l.lemma))
      AND NOT EXISTS (SELECT 1 FROM public.lexemes o
        WHERE o.id <> l.id AND o.pos = 'expression' AND coalesce(o.dictionary_status, 'active') = 'active' AND o.is_learning_lexeme
          AND public.d10_expression_lemma_identity_v1(o.lemma) = public.d10_expression_lemma_identity_v1(l.lemma))
  LOOP
    UPDATE public.lexemes l SET dictionary_exclusion_reason = NULL,
      is_learning_lexeme = coalesce((SELECT (b.payload ->> 'is_learning_lexeme')::boolean
        FROM private.d10_c120117_backup_v1 b WHERE b.key = 'hidden:' || r.id), true),
      updated_at = now()
    WHERE l.id = r.id;
    INSERT INTO private.d10_c120117_backup_v1(key, payload)
    VALUES ('restored:' || r.id || ':' || p_job_id, jsonb_build_object('lexeme_id', r.id, 'lemma', r.lemma, 'job_id', p_job_id))
    ON CONFLICT (key) DO NOTHING;
  END LOOP;

  FOR r IN
    SELECT i.id, btrim(i.normalized_lemma) AS lemma, coalesce(nullif(btrim(i.surface_form), ''), btrim(i.normalized_lemma)) AS disp,
           i.result_summary ->> 'expression_subtype' AS sub
    FROM public.lexeme_processing_items i
    WHERE i.job_id = p_job_id AND i.id = ANY (coalesce(p_item_ids, '{}'::uuid[]))
      AND i.match_type = 'expression' AND i.expression_id IS NULL AND i.current_stage = 'source_checks'
      AND nullif(btrim(i.normalized_lemma), '') IS NOT NULL
      AND EXISTS (SELECT 1 FROM public.lexeme_source_checks sc
        WHERE sc.item_id = i.id AND sc.status IN ('done', 'partial')
          AND ((sc.registered_entry = true AND sc.evidence ->> 'original_quality' IN ('registered_entry', 'structured_entry_match'))
            OR (sc.whole_unit_match = true AND sc.evidence ->> 'original_quality' = 'structured_entry_match')))
    ORDER BY i.id
  LOOP
    v_id := public.upsert_expression_catalog(p_lemma => r.lemma, p_display_form => r.disp, p_expression_subtype => r.sub,
      p_source => 'pipeline_promotion',
      p_raw_json => jsonb_build_object('job_id', p_job_id, 'item_id', r.id, 'bound_by', 'C-1201-11'),
      p_verification => 'verified_dictionary');
    -- a WORD card of part of speech "expression" this expression already got (the C-1201-11 class) becomes its card
    v_card := NULL;
    SELECT l.id INTO v_card FROM public.lexemes l
    WHERE l.pos = 'expression' AND coalesce(l.dictionary_status, 'active') = 'active' AND l.is_learning_lexeme
      AND public.d10_expression_lemma_identity_v1(l.lemma) = public.d10_expression_lemma_identity_v1(r.lemma)
      AND NOT EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = l.id AND e.id <> v_id)
    ORDER BY l.created_at, l.id LIMIT 1;
    IF v_card IS NOT NULL THEN
      UPDATE public.expression_catalog SET lexeme_id = v_card WHERE id = v_id AND lexeme_id IS NULL;
    END IF;
    UPDATE public.lexeme_processing_items SET expression_id = v_id,
      result_summary = coalesce(result_summary, '{}'::jsonb) || jsonb_build_object('expression_bound', 'C-1201-11',
        'expression_bound_catalog_id', v_id, 'expression_bound_existing_card', v_card),
      updated_at = now()
    WHERE id = r.id;
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END $fn$;
REVOKE ALL ON FUNCTION private.d10_bind_orphan_expression_items_v1(uuid, uuid[]) FROM PUBLIC;

-- Check (read-only)
SELECT 'restore guard' AS part,
  (position('never revive a duplicate' in pg_get_functiondef('private.d10_bind_orphan_expression_items_v1(uuid,uuid[])'::regprocedure)) > 0)::text AS detail
UNION ALL
SELECT 'public entry point', (to_regprocedure('public.d10_bind_orphan_expression_items_v1(uuid,uuid[])') IS NOT NULL)::text;
