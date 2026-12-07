-- 20261207150000_d10_c1207_01b_naob_current_rows_listing_v1.sql  (C-1207-01b, decided 07.12.2026, after the review of C-1207-01)
-- 1. Rows a later snapshot of the same address no longer reproduces are kept (history, published card content), but they
--    are not a basis or hint for a new generation: d10_naob_current_glosses_v1 / d10_naob_current_gloss_ids_v1 return only
--    rows of the latest publication of their address (an address without any publication = before the snapshot era,
--    unchanged as before). They can still locate candidate articles (the proof reads naob_expression_glosses itself).
-- 2. An expression whose own article is found again (fresh snapshot, own anchor) marks ITS rows on other addresses that the
--    latest publication there no longer reproduces as superseded (stale_reason naob_expression_found_elsewhere:<slug>);
--    rows of other expressions are not touched, rows the other address still reproduces stay (an expression may stand in
--    several articles). No mass cleanup.
-- 3. One NAOB search per head word per analysis: private.naob_search_listing_v1 keeps the parsed answer (listing or the
--    direct article) with its time; an expression of the same analysis reuses it (fresh since the job start, rule D15).
--    Choosing the article stays per expression.
-- Adds only. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.d10_naob_current_glosses_v1(p_lemmas text[], p_slugs text[], p_gloss_type text,
  p_with_link boolean DEFAULT false, p_limit integer DEFAULT 100)
RETURNS TABLE(naob_slug text, anchor_id text, expression_lemma text, gloss_text text, gloss_type text,
  context_label text, reference_slug text, reference_anchor_id text)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT g.naob_slug, g.anchor_id, g.expression_lemma, g.gloss_text, g.gloss_type, g.context_label,
         g.reference_slug, g.reference_anchor_id
  FROM public.naob_expression_glosses g
  WHERE g.stale_at IS NULL
    AND (p_gloss_type IS NULL OR g.gloss_type = p_gloss_type)
    AND (p_lemmas IS NULL OR lower(btrim(g.expression_lemma)) = ANY (SELECT lower(btrim(x)) FROM unnest(p_lemmas) x))
    AND (p_slugs IS NULL OR g.naob_slug = ANY (p_slugs))
    AND (NOT coalesce(p_with_link, false) OR g.reference_slug IS NOT NULL)
    AND NOT EXISTS (SELECT 1 FROM private.naob_gloss_publications_v1 p
                    WHERE p.slug = g.naob_slug AND p.source_html_sha256 IS DISTINCT FROM g.source_html_sha256)
  ORDER BY g.naob_slug, g.anchor_id, g.gloss_index
  LIMIT greatest(1, least(coalesce(p_limit, 100), 300));
$fn$;
REVOKE ALL ON FUNCTION public.d10_naob_current_glosses_v1(text[], text[], text, boolean, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_current_glosses_v1(text[], text[], text, boolean, integer) TO service_role;

CREATE OR REPLACE FUNCTION public.d10_naob_current_gloss_ids_v1(p_ids text[])
RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT coalesce(array_agg(g.id::text), '{}')
  FROM public.naob_expression_glosses g
  WHERE g.id::text = ANY (p_ids) AND g.stale_at IS NULL
    AND NOT EXISTS (SELECT 1 FROM private.naob_gloss_publications_v1 p
                    WHERE p.slug = g.naob_slug AND p.source_html_sha256 IS DISTINCT FROM g.source_html_sha256);
$fn$;
REVOKE ALL ON FUNCTION public.d10_naob_current_gloss_ids_v1(text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_current_gloss_ids_v1(text[]) TO service_role;

CREATE OR REPLACE FUNCTION public.d10_naob_supersede_expression_rows_v1(p_forms text[], p_found_slug text, p_found_sha text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE n integer;
BEGIN
  IF coalesce(cardinality(p_forms), 0) = 0 OR nullif(p_found_slug, '') IS NULL OR nullif(p_found_sha, '') IS NULL THEN
    RAISE EXCEPTION 'NAOB_SUPERSEDE_ARGUMENTS_REQUIRED';
  END IF;
  -- the finding must be a row of the current publication of the found address
  IF NOT EXISTS (SELECT 1 FROM private.naob_gloss_publications_v1 p
                 WHERE p.slug = p_found_slug AND p.source_html_sha256 = p_found_sha) THEN
    RAISE EXCEPTION 'NAOB_SUPERSEDE_FOUND_NOT_CURRENT';
  END IF;
  UPDATE public.naob_expression_glosses g
  SET stale_at = now(), stale_reason = 'naob_expression_found_elsewhere:' || p_found_slug
  WHERE g.stale_at IS NULL
    AND lower(btrim(g.expression_lemma)) = ANY (SELECT lower(btrim(x)) FROM unnest(p_forms) x)
    AND g.naob_slug IS DISTINCT FROM p_found_slug
    AND EXISTS (SELECT 1 FROM private.naob_gloss_publications_v1 p
                WHERE p.slug = g.naob_slug AND p.source_html_sha256 IS DISTINCT FROM g.source_html_sha256);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_naob_supersede_expression_rows_v1(text[], text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_supersede_expression_rows_v1(text[], text, text) TO service_role;

CREATE TABLE IF NOT EXISTS private.naob_search_listing_v1 (
  query text PRIMARY KEY,
  answer jsonb NOT NULL,
  fetched_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.naob_search_listing_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.naob_search_listing_v1 FROM PUBLIC, anon, authenticated;

-- the answer fetched since p_fresh_since (the job start), else null
CREATE OR REPLACE FUNCTION public.d10_naob_search_listing_get_v1(p_query text, p_fresh_since timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'private' AS $fn$
  SELECT s.answer FROM private.naob_search_listing_v1 s
  WHERE s.query = lower(btrim(p_query)) AND p_fresh_since IS NOT NULL AND s.fetched_at >= p_fresh_since;
$fn$;
REVOKE ALL ON FUNCTION public.d10_naob_search_listing_get_v1(text, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_search_listing_get_v1(text, timestamptz) TO service_role;

CREATE OR REPLACE FUNCTION public.d10_naob_search_listing_put_v1(p_query text, p_answer jsonb)
RETURNS void LANGUAGE sql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'private' AS $fn$
  INSERT INTO private.naob_search_listing_v1(query, answer, fetched_at)
  VALUES (lower(btrim(p_query)), p_answer, now())
  ON CONFLICT (query) DO UPDATE SET answer = excluded.answer, fetched_at = excluded.fetched_at;
$fn$;
REVOKE ALL ON FUNCTION public.d10_naob_search_listing_put_v1(text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_search_listing_put_v1(text, jsonb) TO service_role;

-- Check (read-only)
SELECT 'current glosses only from the latest publication' AS object,
  pg_get_functiondef('public.d10_naob_current_glosses_v1(text[],text[],text,boolean,integer)'::regprocedure)
    LIKE '%naob_gloss_publications_v1%' AS ok
UNION ALL SELECT 'supersede only rows of this expression not reproduced',
  pg_get_functiondef('public.d10_naob_supersede_expression_rows_v1(text[],text,text)'::regprocedure)
    LIKE '%naob_expression_found_elsewhere%'
UNION ALL SELECT 'search listing reused within an analysis',
  to_regclass('private.naob_search_listing_v1') IS NOT NULL;
