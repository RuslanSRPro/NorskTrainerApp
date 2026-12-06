-- live definition (pg_get_functiondef), overloads: 1

-- args: p_doc jsonb, p_surface text
CREATE OR REPLACE FUNCTION public.runtime_test_token_v1(p_doc jsonb, p_surface text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select coalesce((select t from jsonb_array_elements(coalesce(p_doc#>'{document_graph,sentences,0,analysis,language_graph,sentence_model_v2,tokens}','[]'::jsonb)) t where lower(t->>'surface')=lower(p_surface) order by (t->>'token_index')::int limit 1),'{}'::jsonb);
$function$
