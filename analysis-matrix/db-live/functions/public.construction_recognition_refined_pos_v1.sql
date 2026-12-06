-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_token_index integer
CREATE OR REPLACE FUNCTION public.construction_recognition_refined_pos_v1(p_analysis jsonb, p_token_index integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select x#>>'{refined_local_pos,selected_grammar_pos}'
from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,structural_pos_v1,token_resolutions}','[]'::jsonb)) x
where nullif(x->>'token_index','')::integer=p_token_index
limit 1;
$function$
