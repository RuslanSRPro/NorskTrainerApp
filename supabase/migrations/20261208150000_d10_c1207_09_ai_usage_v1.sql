-- C-1207-09 (decided 08.12.2026): the cost of AI calls per job. ai-enrichment-worker collects one row per model call
-- (stage, provider, model, effort, risk group, items, time, outcome, tokens) and writes the rows of a request once at
-- its end through d10_record_ai_usage_v1 (service_role). Only real job runs (never dry or diagnostic runs).
CREATE TABLE IF NOT EXISTS private.d10_ai_usage_v1 (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  job_id uuid NOT NULL,
  function_name text NOT NULL,
  stage text NOT NULL,
  provider text NOT NULL CHECK (provider IN ('openai', 'gemini')),
  model text NOT NULL,
  effort text,
  risk_group text,
  items integer,
  ms integer,
  outcome text NOT NULL CHECK (outcome IN ('ok', 'http_error', 'timeout', 'error')),
  input_tokens integer,
  cached_tokens integer,
  output_tokens integer,     -- with reasoning / thinking tokens (both providers bill them as output)
  reasoning_tokens integer,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS d10_ai_usage_v1_job ON private.d10_ai_usage_v1 (job_id, created_at);
CREATE INDEX IF NOT EXISTS d10_ai_usage_v1_created ON private.d10_ai_usage_v1 (created_at);
REVOKE ALL ON TABLE private.d10_ai_usage_v1 FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.d10_record_ai_usage_v1(p_job_id uuid, p_function text, p_rows jsonb)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_count integer;
BEGIN
  IF p_job_id IS NULL OR coalesce(p_function, '') = '' OR jsonb_typeof(p_rows) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_rows) > 500 THEN
    RAISE EXCEPTION 'AI_USAGE_INVALID';
  END IF;
  INSERT INTO private.d10_ai_usage_v1 (job_id, function_name, stage, provider, model, effort, risk_group, items, ms, outcome,
    input_tokens, cached_tokens, output_tokens, reasoning_tokens)
  SELECT p_job_id, left(p_function, 80), left(r->>'stage', 80), r->>'provider', left(r->>'model', 80), left(r->>'effort', 20),
         left(r->>'risk_group', 40), (r->>'items')::integer, (r->>'ms')::integer, r->>'outcome',
         (r->>'input_tokens')::integer, (r->>'cached_tokens')::integer, (r->>'output_tokens')::integer,
         (r->>'reasoning_tokens')::integer
  FROM jsonb_array_elements(p_rows) r;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_record_ai_usage_v1(uuid, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_record_ai_usage_v1(uuid, text, jsonb) TO service_role;
