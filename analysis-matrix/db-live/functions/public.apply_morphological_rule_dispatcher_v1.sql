-- live definition (pg_get_functiondef), overloads: 1

-- args: p_doc jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_morphological_rule_dispatcher_v1(p_doc jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare s jsonb; t jsonb; out_s jsonb:='[]'::jsonb; out_t jsonb; d jsonb; oldm jsonb; newm jsonb; surf text; lemma text;
begin
 for s in select value from jsonb_array_elements(coalesce(p_doc#>'{document_graph,sentences}','[]'::jsonb)) loop
   out_t:='[]'::jsonb;
   for t in select value from jsonb_array_elements(coalesce(s#>'{analysis,language_graph,sentence_model_v2,tokens}','[]'::jsonb)) order by nullif(value->>'token_index','')::int loop
     surf:=t->>'surface'; oldm:=coalesce(t->'morphology','{}'::jsonb); lemma:=oldm->>'selected_lemma';
     if t#>>'{pos,selected_grammar_pos}'='adjective' then
       d:=public.dispatch_morphological_rules_v1(surf,lemma,p_release_code);
       t:=jsonb_set(t,'{runtime_rule_evidence,morphological_dispatcher_v1}',d,true);
       if oldm->>'status' in ('ambiguous','no_morph_reading') and d->>'status'='resolved' and d#>'{selected,features}' is not null and d#>'{selected,features}'<>'null'::jsonb then
         newm:=oldm||jsonb_build_object(
           'status','resolved_by_runtime_rule_evidence',
           'features',d#>'{selected,features}',
           'confidence','high',
           'selected_lemma',d#>>'{lexeme_resolution,lemma}',
           'selected_reading_id','runtime_rule:'||(d#>>'{selected,target_form_key}'),
           'selected_source_pos','adjective',
           'runtime_rule_code',d#>>'{selected,rule_code}'
         );
         t:=jsonb_set(t,'{morphology}',newm,true);
       end if;
     end if;
     out_t:=out_t||jsonb_build_array(t);
   end loop;
   s:=jsonb_set(s,'{analysis,language_graph,sentence_model_v2,tokens}',out_t,true);
   s:=jsonb_set(s,'{analysis,language_graph,morphological_rule_dispatcher_v1}',jsonb_build_object('version','morphological-rule-dispatcher-v1','release_code',p_release_code,'status','applied'),true);
   out_s:=out_s||jsonb_build_array(s);
 end loop;
 return jsonb_set(p_doc,'{document_graph,sentences}',out_s,true);
end;
$function$
