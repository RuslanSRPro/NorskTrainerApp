-- live definition (pg_get_functiondef), overloads: 1

-- args: p_doc jsonb
CREATE OR REPLACE FUNCTION public.apply_upstream_capability_closure_v1(p_doc jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare s jsonb; outa jsonb:='[]'::jsonb; ac jsonb; cf jsonb;
begin
 for s in select value from jsonb_array_elements(coalesce(p_doc#>'{document_graph,sentences}','[]'::jsonb)) loop
   ac:=public.build_agreement_controller_bridge_v1(s); cf:=public.build_clause_field_model_v1(s);
   s:=jsonb_set(s,'{analysis,language_graph,agreement_controller_bridge_v1}',ac,true);
   s:=jsonb_set(s,'{analysis,language_graph,clause_field_model_v1}',cf,true);
   outa:=outa||jsonb_build_array(s);
 end loop;
 return jsonb_set(p_doc,'{document_graph,sentences}',outa,true);
end;
$function$
