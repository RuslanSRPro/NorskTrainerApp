-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_indices jsonb
CREATE OR REPLACE FUNCTION public.predicate_build_surface_v1(p_analysis jsonb, p_indices jsonb)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select string_agg(t->>'surface',' ' order by (t->>'token_index')::integer) from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb)) t
where (t->>'token_index')::integer in (select e.value::integer from jsonb_array_elements_text(coalesce(p_indices,'[]'::jsonb)) e(value));
$function$
