-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sentence jsonb
CREATE OR REPLACE FUNCTION public.build_agreement_controller_bridge_v1(p_sentence jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
 d jsonb; ap jsonb; np jsonb; sm jsonb; srcm jsonb; tgtm jsonb; rels jsonb:='[]'::jsonb;
 src int; tgt int; apid text; npid text; srcf jsonb; tgtf jsonb; compatible boolean; rid uuid; rcode text;
begin
 select gr.id,gr.code into rid,rcode from public.grammar_rules gr where gr.code='nrg_rt_v1.structural.agreement_controller.attributive_np' limit 1;
 sm:=coalesce(p_sentence#>'{analysis,language_graph,sentence_model_v2}','{}'::jsonb);
 for d in select value from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,dependencies}','[]'::jsonb))
          where value->>'relation'='agreement_controller'
 loop
   src:=nullif(d->>'source_token_index','')::int; tgt:=nullif(d->>'target_token_index','')::int;
   apid:=null; npid:=null;
   select value->>'id' into apid
   from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,phrase_build_v1,resolved_phrases}','[]'::jsonb))
   where value->>'type'='AP' and nullif(value->>'head_token_index','')::int=src limit 1;
   select value->>'id' into npid
   from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,phrase_build_v1,resolved_phrases}','[]'::jsonb))
   where value->>'type'='NP' and nullif(value->>'head_token_index','')::int=tgt
     and exists(select 1 from jsonb_array_elements_text(coalesce(value->'member_token_indices','[]'::jsonb)) x where x::int=src)
   limit 1;
   if apid is null or npid is null then continue; end if;
   select value into srcm from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,morphology_v1}','[]'::jsonb)) where nullif(value->>'token_index','')::int=src limit 1;
   select value into tgtm from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,morphology_v1}','[]'::jsonb)) where nullif(value->>'token_index','')::int=tgt limit 1;
   srcf:=coalesce(srcm#>'{selected_reading,features}','{}'::jsonb); tgtf:=coalesce(tgtm#>'{selected_reading,features}','{}'::jsonb);
   compatible:=public.morph_agreement_unifies_v1(srcf,tgtf);
   rels:=rels||jsonb_build_array(jsonb_build_object(
     'id','acb1:t'||src||':t'||tgt,
     'status','resolved','relation','agreement_controller',
     'source_entity','AP','source_id',apid,'source_token_index',src,'source_surface',d->>'source_surface',
     'target_entity','NP_head','target_id',npid,'target_token_index',tgt,'target_surface',d->>'target_surface',
     'source_features',srcf,'controller_features',tgtf,'features_unify',compatible,
     'source_evidence','legacy_structural_agreement_controller','source_dependency',d,
     'rule_id',rid,'rule_code',rcode,'reason_code','existing_structural_agreement_controller_canonicalized'
   ));
 end loop;
 return jsonb_build_object('version','agreement-controller-bridge-v1','status','ready','relations',rels,
   'summary',jsonb_build_object('relation_count',jsonb_array_length(rels),'feature_unification_ready_count',(select count(*) from jsonb_array_elements(rels) x where x->>'features_unify' in ('true','false'))));
end;
$function$
