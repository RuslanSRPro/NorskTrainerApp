-- 20261202210000_d10_c1201_17_unconfirmed_expression_cards_v1.sql  (C-1201-17, decided 02.12.2026)
-- Old WORD cards of part of speech "expression" without an expression catalog row (Jul-Aug, the class of C-1201-11:
-- få opp, inn etter, starte for ...) stayed active, grey and untranslated after a fresh analysis said
-- NO_CONFIRMED_WHOLE_UNIT_REGISTRATION (job a6938b72). Decision of the user (02.12): out of TRAINING only, never deleted;
-- the card stays active and visible in search (grey), as the reference cards of function words
-- (is_learning_lexeme = false + an exclusion reason); it comes back to training by itself when a later analysis
-- confirms the expression (rule of 25.11: hide now, raise again automatically).
--  1. backup table; every hidden card is copied there first (whole row)
--  2. private.d10_bind_orphan_expression_items_v1 (called by the promotion through its public entry point, C-1201-12)
--     first RETURNS such a card to training when the item of the page is confirmed as a whole unit (rank 4-5), then binds
--     as before (the restored card is found as active and linked to the catalog row - no second card)
--  3. one-time, out of training: active cards of part of speech "expression" without a catalog row whose LATEST analysis item says
--     NO_CONFIRMED_WHOLE_UNIT_REGISTRATION; cards never analysed again are not touched (listed in the check)
-- Progress and reviews stay on the card. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '120s';

CREATE TABLE IF NOT EXISTS private.d10_c120117_backup_v1(key text PRIMARY KEY, payload jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now());
REVOKE ALL ON TABLE private.d10_c120117_backup_v1 FROM PUBLIC;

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

-- 3. one-time: out of training (whole row backed up first); dictionary_status stays as it is (visible in search)
DROP TABLE IF EXISTS pg_temp.c120117_targets;
CREATE TEMP TABLE c120117_targets AS
WITH cards AS (
  SELECT l.id, l.lemma, public.d10_expression_lemma_identity_v1(l.lemma) AS k
  FROM public.lexemes l
  WHERE l.pos = 'expression' AND coalesce(l.dictionary_status, 'active') = 'active'
    AND coalesce(l.dictionary_exclusion_reason, 'c1201_17_expression_not_confirmed') = 'c1201_17_expression_not_confirmed'
    AND NOT EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = l.id))
SELECT c.id, c.lemma, x.adm, x.job_id, x.created_at
FROM cards c
CROSS JOIN LATERAL (
  SELECT i.result_summary ->> 'admission_reason' AS adm, i.job_id, i.created_at
  FROM public.lexeme_processing_items i
  WHERE i.match_type = 'expression' AND lower(btrim(i.normalized_lemma)) IN (lower(c.k), lower(btrim(c.lemma)))
  ORDER BY i.created_at DESC LIMIT 1) x;

INSERT INTO private.d10_c120117_backup_v1(key, payload)
SELECT 'hidden:' || l.id, to_jsonb(l) FROM public.lexemes l JOIN c120117_targets t ON t.id = l.id
WHERE t.adm = 'NO_CONFIRMED_WHOLE_UNIT_REGISTRATION'
ON CONFLICT (key) DO NOTHING;

UPDATE public.lexemes l SET is_learning_lexeme = false,
  dictionary_exclusion_reason = 'c1201_17_expression_not_confirmed', updated_at = now()
FROM c120117_targets t
WHERE t.id = l.id AND t.adm = 'NO_CONFIRMED_WHOLE_UNIT_REGISTRATION'
  AND EXISTS (SELECT 1 FROM private.d10_c120117_backup_v1 b WHERE b.key = 'hidden:' || l.id);

-- Check (read-only)
SELECT 'out of training now (still in search)' AS part, coalesce(string_agg(l.lemma, ', ' ORDER BY l.lemma), 'none') AS detail
FROM public.lexemes l WHERE l.dictionary_exclusion_reason = 'c1201_17_expression_not_confirmed'
UNION ALL
SELECT 'kept: latest analysis not "not confirmed"', coalesce(string_agg(t.lemma || ' (' || coalesce(t.adm, 'no admission code') || ')', ', ' ORDER BY t.lemma), 'none')
FROM c120117_targets t WHERE t.adm IS DISTINCT FROM 'NO_CONFIRMED_WHOLE_UNIT_REGISTRATION'
UNION ALL
SELECT 'kept: never analysed as an expression', coalesce(string_agg(l.lemma, ', ' ORDER BY l.lemma), 'none')
FROM public.lexemes l
WHERE l.pos = 'expression' AND coalesce(l.dictionary_status, 'active') = 'active'
  AND NOT EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = l.id)
  AND NOT EXISTS (SELECT 1 FROM c120117_targets t WHERE t.id = l.id)
UNION ALL
SELECT 'bind function restores hidden cards',
  (position('c1201_17_expression_not_confirmed' in pg_get_functiondef('private.d10_bind_orphan_expression_items_v1(uuid,uuid[])'::regprocedure)) > 0)::text;
