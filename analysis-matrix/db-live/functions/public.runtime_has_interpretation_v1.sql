-- live definition (pg_get_functiondef), overloads: 1

-- args: p_doc jsonb, p_family text, p_value_key text, p_value text
CREATE OR REPLACE FUNCTION public.runtime_has_interpretation_v1(p_doc jsonb, p_family text, p_value_key text DEFAULT NULL::text, p_value text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select exists(
 select 1 from jsonb_array_elements(coalesce(p_doc#>'{document_graph,sentences,0,analysis,language_graph,interpretation_v2,interpretations}','[]'::jsonb)) i
 where i->>'family'=p_family
   and (p_value_key is null or i#>>array['value',p_value_key]=p_value)
);
$function$
