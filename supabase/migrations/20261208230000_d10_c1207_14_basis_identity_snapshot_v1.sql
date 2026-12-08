-- 20261208230000_d10_c1207_14_basis_identity_snapshot_v1.sql  (C-1207-14, decided 08.12.2026)
-- Query 1068: a publication made before article identities were recorded (07.12, C-1207-01) and unchanged since has no
-- identity row, so C-1207-13 could not verify its node and answered AI_BASIS_LOST for old translations whose basis is
-- intact. d10_naob_basis_identity_v1 (same signature) now also returns, for a CURRENT publication without a recorded
-- identity, the cached page of exactly that publication (naob_article_cache row whose sha256 equals the publication's):
-- the worker derives the identity from it with the same function as the publication (naobIdentityOf) - the identity of
-- the very snapshot that was published, read only. A cache that no longer matches the publication gives nothing (the
-- node stays unverified until stage 1 publishes the new snapshot with its identity). Old identities: unchanged.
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
                || CASE WHEN i.identity IS NULL THEN coalesce((
                     SELECT jsonb_build_object('cache_html', c.html)
                       FROM public.naob_article_cache c
                      WHERE c.normalized_key = p.slug
                        AND encode(sha256(convert_to(c.html, 'UTF8')), 'hex') = p.source_html_sha256), '{}'::jsonb)
                   ELSE '{}'::jsonb END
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

SELECT 'C-1207-14 check' AS step,
  pg_get_functiondef('public.d10_naob_basis_identity_v1(jsonb)'::regprocedure) LIKE '%cache_html%' AS snapshot_identity;
