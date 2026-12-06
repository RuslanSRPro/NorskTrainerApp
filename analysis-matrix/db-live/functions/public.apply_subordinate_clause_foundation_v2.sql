-- live definition (pg_get_functiondef), overloads: 1

-- args: p_doc jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_subordinate_clause_foundation_v2(p_doc jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare s jsonb; outa jsonb:='[]'::jsonb; layer jsonb; cs jsonb; c jsonb; members jsonb;
begin
 for s in select value from jsonb_array_elements(coalesce(p_doc#>'{document_graph,sentences}','[]'::jsonb)) loop
   layer:=public.build_subordinate_clause_foundation_v2(s,p_release_code); cs:='[]'::jsonb;
   for c in select value from jsonb_array_elements(coalesce(layer->'clauses','[]'::jsonb)) loop
     select coalesce(jsonb_agg(v order by v),'[]'::jsonb) into members from (select distinct (x.value)::text::int v from jsonb_array_elements_text(coalesce(c->'member_token_indices','[]'::jsonb)) x(value)) q;
     c:=jsonb_set(c,'{member_token_indices}',members,true); cs:=cs||jsonb_build_array(c);
   end loop;
   layer:=jsonb_set(layer,'{clauses}',cs,true);
   s:=jsonb_set(s,'{analysis,language_graph,subordinate_clause_foundation_v2}',layer,true);
   outa:=outa||jsonb_build_array(s);
 end loop;
 return jsonb_set(p_doc,'{document_graph,sentences}',outa,true);
end;
$function$
