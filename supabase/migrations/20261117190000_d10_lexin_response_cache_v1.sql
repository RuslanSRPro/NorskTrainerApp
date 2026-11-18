-- 20261117190000_d10_lexin_response_cache_v1.sql
-- C-1117-17 (agreed 17.11.2026): Lexin was asked twice per word in one job - by the source check and again by the
-- translation worker ("Отримання перекладів слів"). The source check now asks the bokmål-ukrainsk answer with
-- English (the worker's request) and keeps the full answer here; the translation worker of the same job reads it
-- (fresh_since = job start) instead of asking Lexin again. Rows older than 3 days are removed on write.
BEGIN;

CREATE TABLE IF NOT EXISTS private.d10_lexin_response_cache_v1 (
  query_key text NOT NULL,
  lang text NOT NULL,
  include_eng boolean NOT NULL,
  response jsonb NOT NULL,
  fetched_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (query_key, lang, include_eng)
);
CREATE INDEX IF NOT EXISTS d10_lexin_response_cache_v1_fetched_idx ON private.d10_lexin_response_cache_v1 (fetched_at);
ALTER TABLE private.d10_lexin_response_cache_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_lexin_response_cache_v1 FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.d10_lexin_cache_put_v1(p_query text, p_lang text, p_include_eng boolean, p_response jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, private AS $$
BEGIN
  IF nullif(btrim(p_query), '') IS NULL OR nullif(btrim(p_lang), '') IS NULL OR p_include_eng IS NULL
     OR p_response IS NULL OR jsonb_typeof(p_response) <> 'object' OR pg_column_size(p_response) > 2000000 THEN
    RETURN;
  END IF;
  INSERT INTO private.d10_lexin_response_cache_v1 (query_key, lang, include_eng, response, fetched_at)
  VALUES (lower(btrim(p_query)), btrim(p_lang), p_include_eng, p_response, now())
  ON CONFLICT (query_key, lang, include_eng) DO UPDATE SET response = excluded.response, fetched_at = now();
  DELETE FROM private.d10_lexin_response_cache_v1 WHERE fetched_at < now() - interval '3 days';
END $$;

CREATE OR REPLACE FUNCTION public.d10_lexin_cache_get_v1(p_query text, p_lang text, p_include_eng boolean,
  p_fresh_since timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, private AS $$
  SELECT c.response FROM private.d10_lexin_response_cache_v1 c
  WHERE c.query_key = lower(btrim(p_query)) AND c.lang = btrim(p_lang) AND c.include_eng = p_include_eng
    AND p_fresh_since IS NOT NULL AND c.fetched_at >= p_fresh_since
$$;

REVOKE ALL ON FUNCTION public.d10_lexin_cache_put_v1(text, text, boolean, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_lexin_cache_get_v1(text, text, boolean, timestamptz) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_lexin_cache_put_v1(text, text, boolean, jsonb) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_lexin_cache_get_v1(text, text, boolean, timestamptz) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON private.d10_lexin_response_cache_v1 FROM anon, authenticated';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_lexin_cache_put_v1(text, text, boolean, jsonb) TO service_role';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_lexin_cache_get_v1(text, text, boolean, timestamptz) TO service_role';
  END IF;
END $$;

COMMIT;
