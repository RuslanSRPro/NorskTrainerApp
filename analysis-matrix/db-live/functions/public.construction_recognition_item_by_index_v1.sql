-- live definition (pg_get_functiondef), overloads: 1

-- args: p_array jsonb, p_token_index integer
CREATE OR REPLACE FUNCTION public.construction_recognition_item_by_index_v1(p_array jsonb, p_token_index integer)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select x from jsonb_array_elements(coalesce(p_array,'[]'::jsonb)) x
where nullif(x->>'token_index','')::integer=p_token_index limit 1;
$function$
