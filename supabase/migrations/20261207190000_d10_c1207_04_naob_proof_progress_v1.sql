-- 20261207190000_d10_c1207_04_naob_proof_progress_v1.sql  (C-1207-04, decided 07.12.2026, review of the chain)
-- The NAOB expression proof reads its candidate articles in portions (4 per attempt). The addresses already read for an
-- expression in this analysis are kept here, so the retry of an incomplete check continues with the next portion instead
-- of reading the same first four again. Per job: a new analysis starts from the beginning (rule D15). Adds only.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS private.naob_proof_progress_v1 (
  job_id uuid NOT NULL REFERENCES public.lexeme_processing_jobs(id) ON DELETE CASCADE,
  expression_key text NOT NULL,
  read_slugs text[] NOT NULL DEFAULT '{}',
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (job_id, expression_key)
);
ALTER TABLE private.naob_proof_progress_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.naob_proof_progress_v1 FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.d10_naob_proof_progress_get_v1(p_job_id uuid, p_key text)
RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'private' AS $fn$
  SELECT coalesce((SELECT p.read_slugs FROM private.naob_proof_progress_v1 p
                   WHERE p.job_id = p_job_id AND p.expression_key = lower(btrim(p_key))), '{}');
$fn$;
REVOKE ALL ON FUNCTION public.d10_naob_proof_progress_get_v1(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_proof_progress_get_v1(uuid, text) TO service_role;

-- read slugs are only added (a concurrent attempt never removes what another one read)
CREATE OR REPLACE FUNCTION public.d10_naob_proof_progress_put_v1(p_job_id uuid, p_key text, p_read text[])
RETURNS void LANGUAGE sql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'private' AS $fn$
  INSERT INTO private.naob_proof_progress_v1 AS p (job_id, expression_key, read_slugs)
  VALUES (p_job_id, lower(btrim(p_key)), coalesce(p_read, '{}'))
  ON CONFLICT (job_id, expression_key) DO UPDATE
    SET read_slugs = ARRAY(SELECT DISTINCT x FROM unnest(p.read_slugs || excluded.read_slugs) x ORDER BY x),
        updated_at = now();
$fn$;
REVOKE ALL ON FUNCTION public.d10_naob_proof_progress_put_v1(uuid, text, text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_proof_progress_put_v1(uuid, text, text[]) TO service_role;

-- Check (read-only)
SELECT 'proof progress table' AS object, to_regclass('private.naob_proof_progress_v1') IS NOT NULL AS ok
UNION ALL SELECT 'progress only adds read addresses',
  pg_get_functiondef('public.d10_naob_proof_progress_put_v1(uuid,text,text[])'::regprocedure) LIKE '%p.read_slugs || excluded.read_slugs%';
