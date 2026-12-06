-- live definition (pg_get_functiondef), overloads: 1

-- args: p_gloss text, p_source text
CREATE OR REPLACE FUNCTION public.d10_synonym_gloss_terms_v1(p_gloss text, p_source text)
 RETURNS TABLE(term text, ord integer)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  WITH parts AS (
    SELECT btrim(regexp_replace(regexp_replace(lower(p.part), '\\([^)]*\\)', ' ', 'g'), '\\s+', ' ', 'g'),
             ' .,:!?') AS t, p.ord::integer AS ord
    FROM unnest(string_to_array(coalesce(p_gloss, ''), ';')) WITH ORDINALITY AS p(part, ord)
    -- D10 28.10.2026 (agreed): a bracket INSIDE the phrase (words before and
    -- after it: "treffe (sjødyr) med harpunen") is skipped - cutting it out
    -- makes a phrase that is not in the language. A bracket at the start or
    -- the end ("(prøve å) bringe på det rene", "gjøre lavere (i pris)") is cut.
    WHERE p.part !~ '\\S\\s*\\([^)]*\\)\\s*\\S'
  )
  SELECT t, ord FROM parts
  WHERE t ~ '^[a-zæøåéèêóòôüä-]+( [a-zæøåéèêóòôüä-]+){0,3}$'
    AND length(t) BETWEEN 2 AND 80
    AND t !~ '^(se|jf|jamfør|sml|el|eller|dvs|f\\.eks) '
    AND t <> lower(btrim(regexp_replace(coalesce(p_source, ''), '\\s+', ' ', 'g')))
  ORDER BY ord
  LIMIT 12;
$function$
