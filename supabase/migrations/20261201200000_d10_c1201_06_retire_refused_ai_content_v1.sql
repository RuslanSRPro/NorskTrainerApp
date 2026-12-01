-- 20261201200000_d10_c1201_06_retire_refused_ai_content_v1.sql  (C-1201-06, decided 01.12.2026)
-- Control run a3b6f898: the AI refused frisk (noun) with NO_OWN_MEANING_FOR_POS, but G7 kept the earlier AI
-- translation "новий початок" with its example as "≈" - the app still shows them - and the G7 mark (an UPDATE of the
-- old row) made the job report treat the refusal as made good, so it was not listed (also fremst).
--  1. public.d10_retire_refused_ai_content_v1: on an explicit "no own meaning" refusal the card's AI translations and
--     AI examples go to private.d10_retired_ai_content_v1 and are removed from the card. Lexin / dictionary rows are
--     never touched. Called by ai-enrichment-worker (C-1201-06) instead of the G7 mark for these two refusal codes.
--  2. The same once for the cards whose stored refusal already has such a code (frisk noun and any other).
--  3. get_job_problem_items_v1: a G7 "unconfirmed" mark made in the job is not a translation written in the job.
-- Function change: exact anchor must match once, else nothing changes; old definition backed up; rerun is a no-op.
SET lock_timeout='5s'; SET statement_timeout='30s';
CREATE TABLE IF NOT EXISTS private.d10_retired_ai_content_v1(
  id bigserial PRIMARY KEY, lexeme_id uuid NOT NULL, job_id uuid, reason text NOT NULL, kind text NOT NULL,
  row_data jsonb NOT NULL, retired_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE private.d10_retired_ai_content_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_retired_ai_content_v1 FROM PUBLIC, anon, authenticated;
CREATE INDEX IF NOT EXISTS d10_retired_ai_content_v1_lexeme ON private.d10_retired_ai_content_v1(lexeme_id);

CREATE OR REPLACE FUNCTION public.d10_retire_refused_ai_content_v1(p_lexeme_id uuid, p_job_id uuid, p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
DECLARE v_tr integer := 0; v_ex integer := 0;
BEGIN
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'INTERNAL_SERVICE_AUTH_REQUIRED';
  END IF;
  IF p_lexeme_id IS NULL OR p_reason NOT IN ('NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN') THEN
    RAISE EXCEPTION 'C120106_REASON_NOT_ALLOWED: %', p_reason;
  END IF;
  WITH gone AS (
    DELETE FROM public.entity_translations t
    WHERE t.lexeme_id = p_lexeme_id AND lower(coalesce(t.source, '')) = 'ai_fallback'
    RETURNING to_jsonb(t) AS r)
  INSERT INTO private.d10_retired_ai_content_v1(lexeme_id, job_id, reason, kind, row_data)
  SELECT p_lexeme_id, p_job_id, p_reason, 'translation', r FROM gone;
  GET DIAGNOSTICS v_tr = ROW_COUNT;
  WITH gone AS (
    DELETE FROM public.entity_examples x
    WHERE x.lexeme_id = p_lexeme_id AND lower(coalesce(x.source, '')) = 'ai_fallback'
    RETURNING to_jsonb(x) AS r)
  INSERT INTO private.d10_retired_ai_content_v1(lexeme_id, job_id, reason, kind, row_data)
  SELECT p_lexeme_id, p_job_id, p_reason, 'example', r FROM gone;
  GET DIAGNOSTICS v_ex = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'translations_retired', v_tr, 'examples_retired', v_ex);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_retire_refused_ai_content_v1(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_retire_refused_ai_content_v1(uuid, uuid, text) TO service_role;

-- 2. once: cards whose stored refusal is an explicit "no own meaning" and which still hold AI content
SELECT r.lexeme_id, public.d10_retire_refused_ai_content_v1(r.lexeme_id, r.job_id, r.detail #>> '{review,sense_diagnostic,refusal,code}') AS retired
FROM private.d10_ai_review_rejections_v1 r
WHERE r.detail #>> '{review,sense_diagnostic,refusal,code}' IN ('NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN')
  AND (EXISTS (SELECT 1 FROM public.entity_translations t WHERE t.lexeme_id = r.lexeme_id AND lower(coalesce(t.source, '')) = 'ai_fallback')
    OR EXISTS (SELECT 1 FROM public.entity_examples x WHERE x.lexeme_id = r.lexeme_id AND lower(coalesce(x.source, '')) = 'ai_fallback'));

-- 3. problem list: a G7 mark of this job does not count as a translation written in this job
DO $c120106$ DECLARE d text; n integer;
  a text := 'AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)));';
  b text := E'AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)\n        -- C-1201-06: a G7 "unconfirmed" mark of an old row made in this job is not a translation written in this job\n        AND coalesce((t.enrichment_evidence -> ''g7_unconfirmed'' ->> ''at'')::timestamptz, ''-infinity''::timestamptz)\n            < (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)));';
BEGIN
  d := replace(pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure), chr(13), '');
  IF position('C-1201-06' in d) > 0 THEN RETURN; END IF;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  IF n <> 1 THEN RAISE EXCEPTION 'C120106_ANCHOR_MATCHES_%', n; END IF;
  INSERT INTO private.d10_c120105_backup_v1(key, payload)
  VALUES ('function:get_job_problem_items_v1(uuid):before-C-1201-06', jsonb_build_object('definition', d)) ON CONFLICT DO NOTHING;
  EXECUTE replace(d, a, b);
END $c120106$;

-- Check (read-only, light)
SELECT 'frisk noun now' AS part, jsonb_build_object(
  'ai_translations', (SELECT count(*) FROM public.entity_translations t WHERE t.lexeme_id = '59e6a009-2bd6-48d2-84e2-47eda33e8604'::uuid AND lower(t.source) = 'ai_fallback'),
  'ai_examples', (SELECT count(*) FROM public.entity_examples x WHERE x.lexeme_id = '59e6a009-2bd6-48d2-84e2-47eda33e8604'::uuid AND lower(x.source) = 'ai_fallback'),
  'retired_rows', (SELECT count(*) FROM private.d10_retired_ai_content_v1 WHERE lexeme_id = '59e6a009-2bd6-48d2-84e2-47eda33e8604'::uuid))::text AS detail
UNION ALL
SELECT 'cards retired in total', count(DISTINCT lexeme_id)::text || ' (' || count(*)::text || ' rows)' FROM private.d10_retired_ai_content_v1
UNION ALL
SELECT 'report patched', (position('C-1201-06' in p.prosrc) > 0)::text FROM pg_proc p WHERE p.proname = 'get_job_problem_items_v1';
