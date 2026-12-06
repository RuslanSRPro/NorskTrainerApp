-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.build_clause_attachment_function_resolution_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
 scr jsonb:=coalesce(p_analysis#>'{language_graph,subordinate_construction_recognition_v1}','{}'::jsonb); preds jsonb:=coalesce(p_analysis#>'{language_graph,predicate_build_v1,predicates}','[]'::jsonb); cls jsonb:=coalesce(p_analysis#>'{language_graph,clause_build_v1,clauses}','[]'::jsonb);
 con jsonb; hyp jsonb; mp jsonb; mc jsonb; lex jsonb; frame jsonb; cand jsonb; factsubj jsonb; pref jsonb;
 cands jsonb:='[]'::jsonb; resolved jsonb:='[]'::jsonb; pruned jsonb:='[]'::jsonb; blocked jsonb:='[]'::jsonb;
 cstart int; cend int; chead int; pidx int; pstart int; fam text; cid text; explicit_subject boolean; v_release_id uuid;
begin
 select id into v_release_id from public.grammar_runtime_releases where code=p_release_code;
 if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;

 for con in select value from jsonb_array_elements(coalesce(scr->'constructions','[]'::jsonb)) loop
   cid:=con->>'id'; fam:=con->>'construction_family'; cstart:=nullif(con#>>'{introducer,start_token_index}','')::int; cend:=coalesce(nullif(con#>>'{introducer,end_token_index}','')::int,cstart); chead:=nullif(con->>'finite_token_index','')::int;

   if fam='nominal_at_clause' then
     pruned:=pruned||jsonb_build_array(jsonb_build_object('construction_id',cid,'relation','advcl','status','pruned','constraint','construction_family.nominal_at_clause','reason_code','nominal_at_clause_is_not_adverbial_without_reanalysis','strength','hard'));
     pruned:=pruned||jsonb_build_array(jsonb_build_object('construction_id',cid,'relation','acl','status','pruned','constraint','noun_anchor_absent','reason_code','no_nominal_head_anchor_for_acl','strength','hard'));

     select value into mp from jsonb_array_elements(preds)
       where value->>'status'='resolved' and nullif(value->>'finite_token_index','')::int is not null and nullif(value->>'finite_token_index','')::int<cstart
       order by nullif(value->>'finite_token_index','')::int desc limit 1;
     if mp is not null then
       pidx:=nullif(mp->>'finite_token_index','')::int;
       select value into mc from jsonb_array_elements(cls) where value->>'status'='resolved' and nullif(value->>'finite_token_index','')::int=pidx limit 1;
       explicit_subject:=coalesce(mc->>'subject_status','')='explicit' and nullif(mc->>'subject_token_index','')::int is not null and nullif(mc->>'subject_token_index','')::int<cstart;
       lex:=public.clause_attachment_token_lexeme_v1(p_analysis,pidx);
       if lex->>'status'='resolved' then frame:=public.predicate_complement_frame_assessment_v1(p_release_code,(lex->>'lexeme_id')::uuid,'at_clause'); else frame:=jsonb_build_object('status','lexeme_'||(lex->>'status'),'facts','[]'::jsonb); end if;
       cand:=jsonb_build_object('id','caf1:ccomp:'||(mp->>'id')||':'||cid,'construction_id',cid,'relation','ccomp','syntactic_function','verb_complement','matrix_predicate_id',mp->>'id','matrix_predicate_surface',mp->>'surface','matrix_predicate_token_index',pidx,'embedded_head_token_index',chead,'predicate_lexeme',lex,'frame_assessment',frame,
         'constraints',jsonb_build_array(jsonb_build_object('type','construction_family','value','nominal_at_clause','strength','hard','passed',true),jsonb_build_object('type','matrix_predicate_precedes_clause','strength','hard','passed',true),jsonb_build_object('type','independent_matrix_subject','strength','hard','passed',explicit_subject),jsonb_build_object('type','predicate_complement_frame','strength','categorical','status',frame->>'status')));
       if frame->>'status'='licensed' and explicit_subject then
         cand:=cand||jsonb_build_object('status','resolved','reason_code','unique_source_licensed_nominal_clause_complement_after_pruning','confidence','high','learner_error',false);
         resolved:=resolved||jsonb_build_array(cand);
       elsif frame->>'status'='excluded' then
         cand:=cand||jsonb_build_object('status','pruned','reason_code','source_frame_excludes_at_clause','learner_error',false); pruned:=pruned||jsonb_build_array(cand);
       elsif frame->>'status'='licensed_but_predicate_sense_required' then
         cand:=cand||jsonb_build_object('status','blocked','reason_code','predicate_sense_required_by_source','required_capability','predicate_sense_resolution','learner_error',false); blocked:=blocked||jsonb_build_array(cand); cands:=cands||jsonb_build_array(cand);
       elsif lex->>'status'<>'resolved' then
         cand:=cand||jsonb_build_object('status','blocked','reason_code','matrix_predicate_lexeme_unresolved','required_capability','lexical_resolution','learner_error',false); blocked:=blocked||jsonb_build_array(cand); cands:=cands||jsonb_build_array(cand);
       elsif frame->>'status'='no_frame' then
         cand:=cand||jsonb_build_object('status','blocked','reason_code','no_source_verified_predicate_complement_frame','required_capability','predicate_lexicon_valency_coverage','learner_error',false); blocked:=blocked||jsonb_build_array(cand); cands:=cands||jsonb_build_array(cand);
       elsif not explicit_subject then
         cand:=cand||jsonb_build_object('status','ambiguous','reason_code','matrix_subject_not_independently_resolved','required_capability','matrix_clause_role_resolution','learner_error',false); blocked:=blocked||jsonb_build_array(cand); cands:=cands||jsonb_build_array(cand);
       else cands:=cands||jsonb_build_array(cand); end if;
     else
       blocked:=blocked||jsonb_build_array(jsonb_build_object('construction_id',cid,'relation','ccomp','status','blocked','reason_code','no_preceding_matrix_predicate_resolved','required_capability','matrix_predicate_resolution','learner_error',false));
     end if;

     if cstart=1 then
       factsubj:=public.runtime_constraint_facts_v1(p_release_code,'clause_function_pattern','construction_family','nominal_at_clause','may_function_as','syntactic_function','subject');
       pref:=public.runtime_constraint_facts_v1(p_release_code,'clause_function_pattern','construction_family','nominal_at_clause','subject_position','position','prefield');
       select value into mp from jsonb_array_elements(preds)
       where value->>'status'='resolved' and coalesce(nullif(value->>'span_start','')::int,(select min((z)::int) from jsonb_array_elements_text(coalesce(value->'member_token_indices','[]'::jsonb)) z))>coalesce(nullif(con->>'finite_token_index','')::int,cend)
       order by coalesce(nullif(value->>'span_start','')::int,9999) limit 1;
       cand:=jsonb_build_object('id','caf1:csubj:'||cid,'construction_id',cid,'relation','csubj','syntactic_function','subject','status','candidate','matrix_predicate_id',mp->>'id','matrix_predicate_surface',mp->>'surface','embedded_head_token_index',chead,'source_function_facts',factsubj,'source_position_facts',pref,'reason_code','prefield_nominal_clause_is_strong_subject_candidate_but_fronted_complement_competition_remains','required_capability','matrix_argument_competition_resolution','learner_error',false);
       cands:=cands||jsonb_build_array(cand); blocked:=blocked||jsonb_build_array(cand);
     end if;
   elsif fam like '%adverbial_clause' then
     select value into mp from jsonb_array_elements(preds) where value->>'status'='resolved' and nullif(value->>'finite_token_index','')::int is not null and nullif(value->>'finite_token_index','')::int<cstart order by nullif(value->>'finite_token_index','')::int desc limit 1;
     if mp is not null then
       cand:=jsonb_build_object('id','caf1:advcl:'||(mp->>'id')||':'||cid,'construction_id',cid,'relation','advcl','syntactic_function','adverbial','status','candidate','matrix_predicate_id',mp->>'id','matrix_predicate_surface',mp->>'surface','embedded_head_token_index',chead,'reason_code','adverbial_construction_family_supports_advcl_but_semantic_relation_unresolved','required_capability','adverbial_semantic_relation_resolution','learner_error',false);
       cands:=cands||jsonb_build_array(cand); blocked:=blocked||jsonb_build_array(cand);
     end if;
   end if;
 end loop;

 for hyp in select value from jsonb_array_elements(coalesce(scr->'construction_hypotheses','[]'::jsonb)) loop
   blocked:=blocked||jsonb_build_array(jsonb_build_object('construction_id',hyp->>'id','status','blocked','reason_code','construction_hypothesis_not_attachable','required_capability',case when hyp#>>'{introducer,mwe_status}'='unresolved' then 'multiword_function_expression_resolution' else 'subordinate_clause_core_resolution' end,'learner_error',false));
 end loop;

 return jsonb_build_object('version','clause-attachment-function-resolution-v1','status','ready','release_code',p_release_code,'constraint_contract',public.constraint_pruning_contract_v1(),'candidate_attachments',cands,'resolved_attachments',resolved,'pruned_candidates',pruned,'blocked_or_ambiguous',blocked,
   'summary',jsonb_build_object('construction_count',jsonb_array_length(coalesce(scr->'constructions','[]'::jsonb)),'generated_candidate_count',jsonb_array_length(cands)+jsonb_array_length(resolved),'resolved_attachment_count',jsonb_array_length(resolved),'pruned_candidate_count',jsonb_array_length(pruned),'blocked_or_ambiguous_count',jsonb_array_length(blocked),'learner_error_claims',0));
end;
$function$
