-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pos text, p_form_key text
CREATE OR REPLACE FUNCTION public.morph_form_key_features_v2(p_pos text, p_form_key text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select canonical_features from public.grammar_morph_form_registry_v1 where pos=p_pos and form_key=p_form_key and is_active;$function$
