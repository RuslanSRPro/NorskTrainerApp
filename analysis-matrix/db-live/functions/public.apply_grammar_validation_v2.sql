-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_grammar_validation_v2(p_analysis jsonb, p_release_code text DEFAULT 'runtime-structural-v1.13'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_set(p_analysis,'{language_graph,grammar_validation_v2}',public.resolve_grammar_validation_v2(p_analysis,p_release_code),true);
$function$
