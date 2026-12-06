-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_lemma text, p_forms text[]
CREATE OR REPLACE FUNCTION public.d10_synonym_bm_terms_v1(p_text text, p_lemma text, p_forms text[])
 RETURNS TABLE(term text, ord integer)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  WITH g AS (
    SELECT btrim(p_text) AS t
    WHERE btrim(coalesce(p_text, '')) <> ''
      AND p_text !~* '^\\s*(motsatt|ikke|brukt|om |i |som |se |jf|særlig|især|til |for |med |av |på )'
      AND p_text !~ '[():"«»\\[\\]!?]'
  ), parts AS (
    SELECT lower(btrim(split_part(p.part, ' / ', 1))) AS w, p.n::integer AS n
    FROM g CROSS JOIN LATERAL regexp_split_to_table(g.t, '\\s*[,;]\\s*') WITH ORDINALITY p(part, n)
  )
  SELECT p.w, p.n FROM parts p
  -- the whole item must be a list of short words, at most 8
  WHERE NOT EXISTS (SELECT 1 FROM parts q WHERE q.w !~ '^[[:alpha:]-]+( [[:alpha:]-]+){0,2}$')
    AND (SELECT count(*) FROM parts) <= 8
    AND p.w <> lower(btrim(p_lemma))
    AND p.w <> lower(btrim(p_lemma)) || 's'
    AND NOT (p.w = ANY (array_remove(coalesce(p_forms, '{}'::text[]),NULL)));
$function$
