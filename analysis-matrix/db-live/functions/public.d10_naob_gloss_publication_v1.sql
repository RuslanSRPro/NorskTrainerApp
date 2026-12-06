-- live definition (pg_get_functiondef), overloads: 1

-- args: p_slug text, p_fetched_at timestamp with time zone, p_sha256 text, p_version integer
CREATE OR REPLACE FUNCTION public.d10_naob_gloss_publication_v1(p_slug text, p_fetched_at timestamp with time zone, p_sha256 text, p_version integer)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'private'
AS $function$
 SELECT EXISTS(SELECT 1 FROM private.naob_gloss_publications_v1
 WHERE slug=p_slug AND source_fetched_at=p_fetched_at AND source_html_sha256=p_sha256
 AND extractor_version=p_version)
$function$
