-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_after_token_index integer
CREATE OR REPLACE FUNCTION public.multiword_clause_core_evidence_v1(p_analysis jsonb, p_after_token_index integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare lp jsonb:=coalesce(p_analysis#>'{language_graph,local_pos_v1}','[]'::jsonb); morph jsonb:=coalesce(p_analysis#>'{language_graph,morphology_v1}','[]'::jsonb); toks jsonb:=coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb);
 subj jsonb; fin jsonb; boundary int; sidx int; fidx int;
begin
 select coalesce(min(nullif(x->>'token_index','')::int)-1,(select max(nullif(z->>'token_index','')::int) from jsonb_array_elements(toks) z)) into boundary
 from jsonb_array_elements(toks) x where nullif(x->>'token_index','')::int>p_after_token_index and x->>'token_type'='punctuation';
 select x into subj from jsonb_array_elements(lp) x where nullif(x->>'token_index','')::int>p_after_token_index and nullif(x->>'token_index','')::int<=coalesce(boundary,2147483647)
   and x->>'selected_grammar_pos'='pronoun' order by nullif(x->>'token_index','')::int limit 1;
 sidx:=nullif(subj->>'token_index','')::int;
 if sidx is null then return jsonb_build_object('status','subject_unresolved','after_token_index',p_after_token_index,'boundary_token_index',boundary,'learner_error',false); end if;
 select x into fin from jsonb_array_elements(morph) x where nullif(x->>'token_index','')::int>sidx and nullif(x->>'token_index','')::int<=coalesce(boundary,2147483647)
   and x#>>'{selected_reading,features,VerbForm}'='Fin' order by nullif(x->>'token_index','')::int limit 1;
 fidx:=nullif(fin->>'token_index','')::int;
 if fidx is null then return jsonb_build_object('status','finite_unresolved','subject_token_index',sidx,'subject_surface',subj->>'surface','boundary_token_index',boundary,'learner_error',false); end if;
 return jsonb_build_object('status','resolved','subject_token_index',sidx,'subject_surface',subj->>'surface','finite_token_index',fidx,'finite_surface',fin->>'surface','boundary_token_index',boundary,'evidence_strength','structural','learner_error',false);
end;
$function$
