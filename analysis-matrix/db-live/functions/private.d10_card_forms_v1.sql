-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_card_forms_v1(p_id uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce(array_agg(DISTINCT lower(btrim(v))), '{}'::text[])
  FROM public.lexeme_form_display_v2 d, unnest(d.primary_values || d.alternative_values) v WHERE d.lexeme_id = p_id
$function$
