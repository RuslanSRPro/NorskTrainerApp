-- live definition (pg_get_functiondef), overloads: 1

-- args: p_model jsonb, p_idx integer
CREATE OR REPLACE FUNCTION public.pedagogical_token_surface_v1(p_model jsonb, p_idx integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select t->>'surface' from jsonb_array_elements(coalesce(p_model->'tokens','[]'::jsonb)) t
where nullif(t->>'token_index','')::int=p_idx limit 1;
$function$
