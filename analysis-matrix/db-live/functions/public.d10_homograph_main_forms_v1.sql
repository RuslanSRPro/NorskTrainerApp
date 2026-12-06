-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.d10_homograph_main_forms_v1(p_lexeme_id uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT coalesce(array_agg(DISTINCT lower(btrim(v)) ORDER BY lower(btrim(v))), '{}'::text[])
  FROM public.lexeme_form_display_v2 f
  CROSS JOIN LATERAL unnest(f.primary_values || f.alternative_values) v
  WHERE f.lexeme_id = p_lexeme_id AND f.dictionary_code = 'bm'
    AND nullif(btrim(v), '') IS NOT NULL;
$function$
