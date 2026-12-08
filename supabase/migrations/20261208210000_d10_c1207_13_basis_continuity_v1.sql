-- 20261208210000_d10_c1207_13_basis_continuity_v1.sql  (C-1207-13, decided 08.12.2026)
-- The identity of the basis of an old AI translation is proven by a VERIFIED NAOB article identity (recorded by the
-- publication, C-1207-01) or, for approvals made before identities were recorded, by content (the same native node and
-- the same explanation) - never by a bare node or address (query 1065 B: 1865 nodes appear under slugs of other
-- headwords, 1456 under other numbers of one headword).
--   1. d10_naob_basis_identity_v1(p_items): per item {k, slug, at}: at given -> the identity of that address recorded at
--      or before that time (the old article); at null -> the identity of the CURRENT publication of that address and the
--      native nodes (anchor_id_source = 'naob') of its current rows. Read only.
--   2. get_job_problem_items_v1: AI_BASIS_LOST is its own reason 'ai_basis_continuity' (the continuity of the meaning
--      basis was not proven; the old translation is kept and not re-checked) instead of the generic 'enrichment_error'.
--      The live definition is changed in place (one added line, archived first); safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '120s';

CREATE OR REPLACE FUNCTION public.d10_naob_basis_identity_v1(p_items jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT coalesce(jsonb_object_agg(x.k, x.v), '{}'::jsonb)
  FROM (
    SELECT it->>'k' AS k,
      CASE WHEN nullif(it->>'at', '') IS NOT NULL THEN
        (SELECT jsonb_build_object('identity', i.identity, 'sha', i.source_html_sha256, 'fetched_at', i.source_fetched_at)
           FROM private.naob_article_identity_v1 i
          WHERE i.slug = it->>'slug' AND i.source_fetched_at <= (it->>'at')::timestamptz
          ORDER BY i.source_fetched_at DESC LIMIT 1)
      ELSE
        (SELECT jsonb_build_object('identity', i.identity, 'sha', p.source_html_sha256, 'fetched_at', p.source_fetched_at,
                  'native_anchors', coalesce((SELECT jsonb_agg(DISTINCT g.anchor_id)
                                                FROM public.naob_expression_glosses g
                                               WHERE g.naob_slug = p.slug AND g.source_html_sha256 = p.source_html_sha256
                                                 AND g.stale_at IS NULL AND g.anchor_id_source = 'naob' AND g.anchor_id IS NOT NULL), '[]'::jsonb))
           FROM private.naob_gloss_publications_v1 p
           LEFT JOIN private.naob_article_identity_v1 i ON i.slug = p.slug AND i.source_html_sha256 = p.source_html_sha256
          WHERE p.slug = it->>'slug')
      END AS v
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_items) = 'array' THEN p_items ELSE '[]'::jsonb END) it
    WHERE coalesce(it->>'k', '') <> '' AND coalesce(it->>'slug', '') <> ''
  ) x WHERE x.v IS NOT NULL;
$fn$;
REVOKE ALL ON FUNCTION public.d10_naob_basis_identity_v1(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_basis_identity_v1(jsonb) TO service_role;

CREATE TABLE IF NOT EXISTS private.d10_function_archive_v1 (
  key text PRIMARY KEY, function_name text NOT NULL, definition text NOT NULL, archived_at timestamptz NOT NULL DEFAULT now());
REVOKE ALL ON private.d10_function_archive_v1 FROM PUBLIC, anon, authenticated;

DO $do$
DECLARE d text; anchor text := $a$      WHEN s.last_error LIKE '%AI_REVIEW_PROTOCOL_ERROR%' THEN 'ai_review_protocol_error'$a$;
BEGIN
  d := pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure);
  IF position('ai_basis_continuity' IN d) > 0 THEN RETURN; END IF;
  IF (length(d) - length(replace(d, anchor, ''))) / length(anchor) <> 1 THEN
    RAISE EXCEPTION 'C120713_PROBLEM_ITEMS_ANCHOR_NOT_UNIQUE';
  END IF;
  INSERT INTO private.d10_function_archive_v1(key, function_name, definition)
  VALUES ('c1207-13:public.get_job_problem_items_v1(uuid)', 'public.get_job_problem_items_v1(uuid)', d)
  ON CONFLICT (key) DO NOTHING;
  d := replace(d, anchor,
    $r$      -- C-1207-13: the continuity of the meaning basis was not proven - the old translation is kept, not re-checked;
      -- not "the expression is not in the dictionary" and not a refusal of the translation
      WHEN s.last_error LIKE '%AI_BASIS_LOST%' THEN 'ai_basis_continuity'
$r$ || anchor);
  EXECUTE d;
END $do$;

SELECT 'C-1207-13 check' AS step,
  to_regprocedure('public.d10_naob_basis_identity_v1(jsonb)') IS NOT NULL AS identity_fn,
  pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure) LIKE '%ai_basis_continuity%' AS problem_reason;
