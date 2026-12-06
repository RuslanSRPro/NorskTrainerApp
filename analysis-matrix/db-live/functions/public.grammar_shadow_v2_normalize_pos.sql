-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pos text
CREATE OR REPLACE FUNCTION public.grammar_shadow_v2_normalize_pos(p_pos text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE
    WHEN nullif(
           lower(trim(coalesce(p_pos,''))),
           ''
         ) IS NULL
    THEN NULL

    WHEN lower(trim(p_pos))='unknown'
    THEN NULL

    ELSE lower(trim(p_pos))
  END;
$function$
