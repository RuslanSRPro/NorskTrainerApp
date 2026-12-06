-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.build_subordinate_construction_recognition_v2(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare base jsonb:=public.build_subordinate_construction_recognition_v1(p_analysis,p_release_code); mwe jsonb:=coalesce(p_analysis#>'{language_graph,multiword_function_expression_v1}','{}'::jsonb); scf jsonb:=coalesce(p_analysis#>'{language_graph,subordinate_clause_foundation_v2}','{}'::jsonb); outc jsonb:='[]'::jsonb; outh jsonb:='[]'::jsonb; c jsonb; h jsonb; e jsonb; clause jsonb; fam text;
begin
 for c in select x from jsonb_array_elements(coalesce(base->'constructions','[]'::jsonb)) x loop
   select x into clause from jsonb_array_elements(coalesce(scf->'clauses','[]'::jsonb)) x where x->>'id'=c->>'clause_id' limit 1;
   if clause->>'mwe_expression_id' is not null then
     select x into e from jsonb_array_elements(coalesce(mwe->'resolved_expressions','[]'::jsonb)) x where x->>'id'=clause->>'mwe_expression_id' limit 1;
     fam:=case e->>'function_class' when 'negative_conditional_subjunction' then 'med_mindre_conditional_adverbial_clause' when 'conditional_subjunction' then replace(e->>'mwe_code','mwe.subordinate.','')||'_conditional_adverbial_clause' else 'multiword_adverbial_clause' end;
     c:=c||jsonb_build_object('construction_family',fam,'mwe_expression_id',e->>'id','introducer',jsonb_build_object('surface',e->>'surface','marker_type','multiword_subjunction','start_token_index',e->>'start_token_index','end_token_index',e->>'end_token_index','mwe_status','resolved'),'reason_code','source_verified_multiword_introducer_with_resolved_clause_core','source_mwe',e);
   end if;
   outc:=outc||jsonb_build_array(c); clause:=null; e:=null;
 end loop;
 for h in select x from jsonb_array_elements(coalesce(base->'construction_hypotheses','[]'::jsonb)) x loop
   select x into e from jsonb_array_elements(coalesce(mwe->'candidate_expressions','[]'::jsonb)) x where nullif(x->>'start_token_index','')::int=nullif(h#>>'{introducer,start_token_index}','')::int and nullif(x->>'end_token_index','')::int=nullif(h#>>'{introducer,end_token_index}','')::int limit 1;
   if e is not null then h:=h||jsonb_build_object('mwe_expression_id',e->>'id','multiword_resolution',e); end if;
   outh:=outh||jsonb_build_array(h); e:=null;
 end loop;
 base:=jsonb_set(base,'{constructions}',outc,true); base:=jsonb_set(base,'{construction_hypotheses}',outh,true);
 return base||jsonb_build_object('version','subordinate-construction-recognition-v2','multiword_resolution_input','multiword-function-expression-v1');
end;
$function$
