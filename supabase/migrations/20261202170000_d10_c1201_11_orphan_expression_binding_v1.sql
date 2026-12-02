-- 20261202170000_d10_c1201_11_orphan_expression_binding_v1.sql  (C-1201-11, decided 02.12.2026)
-- A dictionary-confirmed expression item WITHOUT an expression catalog row (a word-list entry candidate, a generated
-- candidate) was promoted by promote_verification_results_for_job as a WORD card of part of speech "expression"
-- (branch "expression_id is null"): no catalog row, no expression enrichment, no translation / example
-- ("holde seg inne", job fca36d84: NAOB uttrykk of the article "inne", rank 5).
-- Now, before the branches split, such an item of the promotion page gets a catalog row (upsert_expression_catalog)
-- and takes the expression branch (expression_promoted -> enrichment queue -> d10_publish_job_expression_cards_v1).
-- Only whole-unit confirmation counts (rank 4-5: own entry / sub-article: registered_entry with quality
-- registered_entry / structured_entry_match, or whole_unit_match with structured_entry_match). Usage examples (rank 3,
-- "spise middag") stay NO_CONFIRMED_WHOLE_UNIT_REGISTRATION. A WORD card this expression already got (this class) is
-- linked to the new catalog row, so the publisher reuses it instead of creating a second card.
-- Anchored patch of the live promotion text (exactly one match, else nothing changes); backup kept. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS private.d10_c120111_backup_v1(key text PRIMARY KEY, payload text, created_at timestamptz DEFAULT now());
INSERT INTO private.d10_c120111_backup_v1(key, payload)
SELECT 'fn:' || p.oid::regprocedure::text, pg_get_functiondef(p.oid)
FROM pg_proc p WHERE p.oid = 'public.promote_verification_results_for_job(uuid,integer)'::regprocedure
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION private.d10_bind_orphan_expression_items_v1(p_job_id uuid, p_item_ids uuid[])
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
DECLARE r record; v_id uuid; v_card uuid; v_n integer := 0;
BEGIN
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

DO $do$
DECLARE v_def text; v_n integer;
  v_anchor constant text := 'ORDER BY i\.id LIMIT greatest\(1,least\(coalesce\(p_limit,10\),50\)\)\s*\n\s*\) page;';
  v_repl constant text := $r$\&
  -- C-1201-11: a dictionary-confirmed expression item without a catalog row gets one now and takes the expression
  -- branch below (was: promoted as a WORD card of part of speech "expression")
  PERFORM private.d10_bind_orphan_expression_items_v1(p_job_id, v_item_ids);$r$;
BEGIN
  v_def := pg_get_functiondef('public.promote_verification_results_for_job(uuid,integer)'::regprocedure);
  IF position('d10_bind_orphan_expression_items_v1' in v_def) > 0 THEN RAISE NOTICE 'promotion already patched'; RETURN; END IF;
  SELECT count(*) INTO v_n FROM regexp_matches(v_def, v_anchor, 'g');
  IF v_n <> 1 THEN RAISE EXCEPTION 'C120111_PROMOTION_ANCHOR_MATCHES_%', v_n; END IF;
  EXECUTE regexp_replace(v_def, v_anchor, v_repl);
END $do$;

-- Check (read-only, light)
SELECT 'promotion patched' AS part,
  (position('PERFORM private.d10_bind_orphan_expression_items_v1(p_job_id, v_item_ids);' in
     pg_get_functiondef('public.promote_verification_results_for_job(uuid,integer)'::regprocedure)) > 0)::text AS detail
UNION ALL
SELECT 'bind function', (to_regprocedure('private.d10_bind_orphan_expression_items_v1(uuid,uuid[])') IS NOT NULL)::text
UNION ALL
SELECT 'holde seg inne: catalog row now', coalesce((SELECT e.id::text || ' -> card ' || coalesce(e.lexeme_id::text, '-')
  FROM public.expression_catalog e WHERE e.normalized_key = 'holde seg inne'), 'none yet (created at the next analysis)');
