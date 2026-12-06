-- live definition (pg_get_functiondef), overloads: 1

-- args: p_items jsonb, p_idx integer
CREATE OR REPLACE FUNCTION public.phrase_build_item_by_index_v1(p_items jsonb, p_idx integer)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select x
from jsonb_array_elements(coalesce(p_items,'[]'::jsonb)) x
where nullif(x->>'token_index','')::integer=p_idx
limit 1;
$function$
