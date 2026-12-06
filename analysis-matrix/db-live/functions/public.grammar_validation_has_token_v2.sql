-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_idx integer
CREATE OR REPLACE FUNCTION public.grammar_validation_has_token_v2(p_analysis jsonb, p_idx integer)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select exists(
  select 1 from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb)) t
  where nullif(t->>'token_index','')::integer=p_idx
);
$function$
