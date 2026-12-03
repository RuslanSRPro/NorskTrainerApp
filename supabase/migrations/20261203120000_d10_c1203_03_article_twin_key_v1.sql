-- 20261203120000_d10_c1203_03_article_twin_key_v1.sql  (C-1203-03, decided 03.12.2026)
-- «glad laks» and «en glad laks» were two catalog rows (and two cards): a writer looked an expression up by its exact key,
-- and the key kept the leading article (only «å » is dropped by the TS identity key; the NAOB bind uses the text as it is).
-- Rule (user, 03.12): a leading en/ei/et does not make an expression another one. Here only the LOOKUP is changed: before a
-- writer creates a catalog row it asks for the key to look up. Exact key first; else the one row whose key is the same
-- with / without en|ei|et, if it has an active expression card; else the key as given. Nothing is dropped globally,
-- stored keys are not rewritten, a base of one word is never matched ("en gang" / "gang").
--   private.d10_article_twin_keys_v1(text)   pure: the spellings to look for
--   private.d10_catalog_resolve_key_v1(text) lookup key (stable, reads the catalog)
--   public.d10_catalog_resolve_key_v1(text)  the same for the Edge Functions (service_role only)
--   public.d10_naob_family_bind_v3           anchored live patch: the catalog lookup before the insert uses the resolved key
-- One block patches the function or nothing changes. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION private.d10_article_twin_keys_v1(p_key text)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path TO pg_catalog AS $f$
DECLARE k text := lower(btrim(coalesce(p_key, '')));
BEGIN
  IF k ~ '^(en|ei|et)[[:space:]]+' THEN
    k := btrim(regexp_replace(k, '^(en|ei|et)[[:space:]]+', ''));
    IF k ~ '[[:space:]]' THEN RETURN ARRAY[k]; END IF;
    RETURN ARRAY[]::text[];
  END IF;
  IF k ~ '[[:space:]]' THEN RETURN ARRAY['en ' || k, 'ei ' || k, 'et ' || k]; END IF;
  RETURN ARRAY[]::text[];
END $f$;

CREATE OR REPLACE FUNCTION private.d10_catalog_resolve_key_v1(p_key text)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
DECLARE found text[];
BEGIN
  IF p_key IS NULL OR btrim(p_key) = '' THEN RETURN p_key; END IF;
  IF EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.normalized_key = p_key) THEN RETURN p_key; END IF;
  SELECT array_agg(e.normalized_key) INTO found
  FROM public.expression_catalog e
  JOIN public.lexemes l ON l.id = e.lexeme_id
  WHERE lower(btrim(e.normalized_key)) = ANY (private.d10_article_twin_keys_v1(p_key))
    AND l.pos = 'expression' AND coalesce(l.dictionary_status, 'active') = 'active';
  IF found IS NOT NULL AND cardinality(found) = 1 THEN RETURN found[1]; END IF;
  RETURN p_key;
END $f$;

CREATE OR REPLACE FUNCTION public.d10_catalog_resolve_key_v1(p_key text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  SELECT private.d10_catalog_resolve_key_v1(p_key)
$f$;

REVOKE ALL ON FUNCTION private.d10_article_twin_keys_v1(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.d10_catalog_resolve_key_v1(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.d10_catalog_resolve_key_v1(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_catalog_resolve_key_v1(text) TO service_role;

CREATE TABLE IF NOT EXISTS private.d10_c120303_backup_v1(key text PRIMARY KEY, payload text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now());
REVOKE ALL ON TABLE private.d10_c120303_backup_v1 FROM PUBLIC;

CREATE OR REPLACE FUNCTION pg_temp.c120303_patch(p_fn regprocedure, p_anchor text, p_new text, p_count integer)
RETURNS text LANGUAGE plpgsql AS $p$
DECLARE d text; n integer;
BEGIN
  d := replace(pg_get_functiondef(p_fn), chr(13), '');
  IF position('C-1203-03' in d) > 0 THEN RETURN p_fn::text || ': already patched'; END IF;
  INSERT INTO private.d10_c120303_backup_v1(key, payload) VALUES ('fn:' || p_fn::text, d) ON CONFLICT (key) DO NOTHING;
  n := (length(d) - length(replace(d, p_anchor, ''))) / length(p_anchor);
  IF n <> p_count THEN RAISE EXCEPTION 'C120303_ANCHOR in %: found %, expected %', p_fn::text, n, p_count; END IF;
  EXECUTE replace(d, p_anchor, p_new);
  RETURN p_fn::text || ': patched';
END $p$;

DO $do$ BEGIN
  PERFORM pg_temp.c120303_patch('public.d10_naob_family_bind_v3(uuid,text[])'::regprocedure,
    $a$v_id := v_c.existing_id;$a$,
    $b$v_id := v_c.existing_id;
    IF v_id IS NULL THEN  -- C-1203-03: the same expression with / without en|ei|et is one catalog row
      SELECT e.id INTO v_id FROM public.expression_catalog e
      WHERE e.normalized_key = private.d10_catalog_resolve_key_v1(v_c.expr) LIMIT 1;
    END IF;$b$, 1);
END $do$;

-- Probe (read-only; fails the whole script when something is wrong)
DO $probe$
DECLARE r record; got text;
BEGIN
  IF private.d10_article_twin_keys_v1('glad laks') IS DISTINCT FROM ARRAY['en glad laks','ei glad laks','et glad laks'] THEN
    RAISE EXCEPTION 'C120303_PROBE_FAILED twin keys without article'; END IF;
  IF private.d10_article_twin_keys_v1('En  glad laks') IS DISTINCT FROM ARRAY['glad laks'] THEN
    RAISE EXCEPTION 'C120303_PROBE_FAILED twin keys with article'; END IF;
  IF cardinality(private.d10_article_twin_keys_v1('en gang')) <> 0 OR cardinality(private.d10_article_twin_keys_v1('gang')) <> 0 THEN
    RAISE EXCEPTION 'C120303_PROBE_FAILED one-word base'; END IF;
  IF private.d10_catalog_resolve_key_v1('zzqx nonexistent probe') IS DISTINCT FROM 'zzqx nonexistent probe' THEN
    RAISE EXCEPTION 'C120303_PROBE_FAILED unknown key'; END IF;
  -- on live data: a row with an article key, an active expression card and no twin without the article must be found
  FOR r IN
    SELECT e.normalized_key AS k, btrim(regexp_replace(lower(e.normalized_key), '^(en|ei|et)[[:space:]]+', '')) AS base
    FROM public.expression_catalog e JOIN public.lexemes l ON l.id = e.lexeme_id
    WHERE e.normalized_key ~ '^(en|ei|et) .+ .+' AND l.pos = 'expression' AND coalesce(l.dictionary_status, 'active') = 'active'
      AND NOT EXISTS (SELECT 1 FROM public.expression_catalog x WHERE x.normalized_key = btrim(regexp_replace(lower(e.normalized_key), '^(en|ei|et)[[:space:]]+', '')))
      AND (SELECT count(*) FROM public.expression_catalog x JOIN public.lexemes lx ON lx.id = x.lexeme_id
           WHERE lower(btrim(x.normalized_key)) = ANY (ARRAY['en ' || btrim(regexp_replace(lower(e.normalized_key), '^(en|ei|et)[[:space:]]+', '')),
              'ei ' || btrim(regexp_replace(lower(e.normalized_key), '^(en|ei|et)[[:space:]]+', '')),
              'et ' || btrim(regexp_replace(lower(e.normalized_key), '^(en|ei|et)[[:space:]]+', ''))])
             AND lx.pos = 'expression' AND coalesce(lx.dictionary_status, 'active') = 'active') = 1
    LIMIT 3
  LOOP
    got := private.d10_catalog_resolve_key_v1(r.base);
    IF got IS DISTINCT FROM r.k THEN RAISE EXCEPTION 'C120303_PROBE_FAILED live twin: % -> % (expected %)', r.base, got, r.k; END IF;
  END LOOP;
END $probe$;

-- Check (read-only)
SELECT 'bind_v3 patched (expected true)' AS part,
       (position('C-1203-03' in pg_get_functiondef('public.d10_naob_family_bind_v3(uuid,text[])'::regprocedure)) > 0)::text AS detail
UNION ALL SELECT 'resolve("glad laks") on live data (both rows exist: exact key stays)', private.d10_catalog_resolve_key_v1('glad laks')
UNION ALL SELECT 'resolve("en glad laks")', private.d10_catalog_resolve_key_v1('en glad laks');
