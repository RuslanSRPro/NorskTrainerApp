-- 20261201210000_d10_c1201_07_expression_approx_and_g7_retire_v1.sql  (C-1201-07, decided 01.12.2026)
-- Server part of C-1201-07 (code part: ai-enrichment-worker):
--  * expressions without whole-unit confirmation get the approximate path ("≈") instead of no AI at all; the AI may
--    refuse NOT_A_FIXED_EXPRESSION (confirmed: a free combination) or MEANING_UNKNOWN;
--  * an earlier AI translation / example is kept only if it passes today's review; when it fails AND the new generation
--    fails too it is retired (was: kept as "≈" by G7).
-- public.d10_retire_refused_ai_content_v2 serves words and expressions; v1 (words, C-1201-06) stays for the deployed
-- worker until it is replaced. Nothing is retired by this migration itself: the next analysis of a card decides.
SET lock_timeout='5s'; SET statement_timeout='30s';
ALTER TABLE private.d10_retired_ai_content_v1 ALTER COLUMN lexeme_id DROP NOT NULL;
ALTER TABLE private.d10_retired_ai_content_v1 ADD COLUMN IF NOT EXISTS expression_id uuid;
CREATE INDEX IF NOT EXISTS d10_retired_ai_content_v1_expression ON private.d10_retired_ai_content_v1(expression_id);

CREATE OR REPLACE FUNCTION public.d10_retire_refused_ai_content_v2(p_lexeme_id uuid, p_expression_id uuid, p_job_id uuid, p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
DECLARE v_tr integer := 0; v_ex integer := 0;
BEGIN
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'INTERNAL_SERVICE_AUTH_REQUIRED';
  END IF;
  IF p_lexeme_id IS NULL AND p_expression_id IS NULL THEN RAISE EXCEPTION 'C120107_TARGET_REQUIRED'; END IF;
  IF p_reason NOT IN ('NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN', 'NOT_A_FIXED_EXPRESSION', 'G7_OLD_AND_NEW_REFUSED') THEN
    RAISE EXCEPTION 'C120107_REASON_NOT_ALLOWED: %', p_reason;
  END IF;
  WITH gone AS (
    DELETE FROM public.entity_translations t
    WHERE lower(coalesce(t.source, '')) = 'ai_fallback'
      AND ((p_lexeme_id IS NOT NULL AND t.lexeme_id = p_lexeme_id) OR (p_expression_id IS NOT NULL AND t.expression_id = p_expression_id))
    RETURNING to_jsonb(t) AS r)
  INSERT INTO private.d10_retired_ai_content_v1(lexeme_id, expression_id, job_id, reason, kind, row_data)
  SELECT p_lexeme_id, p_expression_id, p_job_id, p_reason, 'translation', r FROM gone;
  GET DIAGNOSTICS v_tr = ROW_COUNT;
  WITH gone AS (
    DELETE FROM public.entity_examples x
    WHERE lower(coalesce(x.source, '')) = 'ai_fallback'
      AND ((p_lexeme_id IS NOT NULL AND x.lexeme_id = p_lexeme_id) OR (p_expression_id IS NOT NULL AND x.expression_id = p_expression_id))
    RETURNING to_jsonb(x) AS r)
  INSERT INTO private.d10_retired_ai_content_v1(lexeme_id, expression_id, job_id, reason, kind, row_data)
  SELECT p_lexeme_id, p_expression_id, p_job_id, p_reason, 'example', r FROM gone;
  GET DIAGNOSTICS v_ex = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'translations_retired', v_tr, 'examples_retired', v_ex);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_retire_refused_ai_content_v2(uuid, uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_retire_refused_ai_content_v2(uuid, uuid, uuid, text) TO service_role;

-- Check (read-only, light): the function exists, grants are right, the backup table takes expressions
SELECT 'function v2' AS part, (to_regprocedure('public.d10_retire_refused_ai_content_v2(uuid,uuid,uuid,text)') IS NOT NULL)::text AS detail
UNION ALL
SELECT 'anon may execute', has_function_privilege('anon', 'public.d10_retire_refused_ai_content_v2(uuid,uuid,uuid,text)', 'execute')::text
UNION ALL
SELECT 'backup has expression_id', (EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'private'
  AND table_name = 'd10_retired_ai_content_v1' AND column_name = 'expression_id'))::text;
