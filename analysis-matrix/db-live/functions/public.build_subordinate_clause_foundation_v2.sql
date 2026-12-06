-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sentence jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.build_subordinate_clause_foundation_v2(p_sentence jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
 tokens jsonb:=coalesce(p_sentence#>'{analysis,language_graph,sentence_model_v2,tokens}','[]'::jsonb);
 phrases jsonb:=coalesce(p_sentence#>'{analysis,language_graph,phrase_build_v1,resolved_phrases}','[]'::jsonb);
 baseclauses jsonb:=coalesce(p_sentence#>'{analysis,language_graph,clause_build_v1,clauses}','[]'::jsonb);
 clauses jsonb:='[]'::jsonb; fields jsonb:='[]'::jsonb; schemas jsonb:='[]'::jsonb; deferred jsonb:='[]'::jsonb;
 tok jsonb; t2 jsonb; m jsonb; lc jsonb; conn jsonb; existing jsonb; vp jsonb;
 cidx int; sidx int; fidx int; boundary int; next_conn int; pidx int; adv_idx int; span_end int;
 ssurf text; fsurf text; csurf text; surface_core text; advs jsonb; members jsonb; ro jsonb; schema_status text;
 rid_conn uuid; rcode_conn text; rid_schema uuid; rcode_schema text; rid_adv uuid; rcode_adv text; rid_rel uuid; rcode_rel text;
 source_clause_id text; source_vp_id text; connector_count int:=0; resolved_count int:=0; deferred_count int:=0; b_count int:=0; adv_count int:=0; order_sat int:=0; order_conflict int:=0;
begin
 select id,code into rid_conn,rcode_conn from public.grammar_rules where code='nrg_rt_v1.structural.schema.b.connector_field' limit 1;
 select id,code into rid_schema,rcode_schema from public.grammar_rules where code='nrg_rt_v1.structural.schema.b.subordinate_default' limit 1;
 select id,code into rid_adv,rcode_adv from public.grammar_rules where code='nrg_rt_v1.structural.sentence_adverbial.midfield' limit 1;
 select id,code into rid_rel,rcode_rel from public.grammar_rules where code='nrg_rt_v1.word_order.schema_a_b.finite_adverbial.schema_b' limit 1;

 for tok in select value from jsonb_array_elements(tokens) order by nullif(value->>'token_index','')::int loop
   conn:=public.subordinate_connector_match_v2(tok,p_release_code);
   if not coalesce((conn->>'matched')::boolean,false) then continue; end if;
   connector_count:=connector_count+1;
   cidx:=nullif(tok->>'token_index','')::int;
   if cidx is null then continue; end if;

   -- Boundary is next explicit connector or punctuation, whichever comes first.
   boundary:=coalesce((select max((x->>'token_index')::int) from jsonb_array_elements(tokens) x where x->>'token_type'<>'punctuation'),cidx);
   select min((x->>'token_index')::int) into next_conn
   from jsonb_array_elements(tokens) x
   where (x->>'token_index')::int>cidx
     and coalesce((public.subordinate_connector_match_v2(x,p_release_code)->>'matched')::boolean,false);
   if next_conn is not null then boundary:=least(boundary,next_conn-1); end if;
   select min((x->>'token_index')::int)-1 into pidx
   from jsonb_array_elements(tokens) x
   where (x->>'token_index')::int>cidx and x->>'token_type'='punctuation';
   if pidx is not null then boundary:=least(boundary,pidx); end if;

   -- V1 explicit-subject policy: resolved subject pronoun lexical class.
   select (x->>'token_index')::int, x->>'surface' into sidx,ssurf
   from jsonb_array_elements(tokens) x
   where (x->>'token_index')::int>cidx and (x->>'token_index')::int<=boundary
     and x#>>'{pos,selected_grammar_pos}'='pronoun'
     and exists(select 1 from jsonb_array_elements(coalesce(x->'lexical_classes','[]'::jsonb)) z where z->>'class_code'='subject_pronoun')
   order by (x->>'token_index')::int limit 1;

   if sidx is null then
     deferred_count:=deferred_count+1;
     deferred:=deferred||jsonb_build_array(jsonb_build_object(
       'status','deferred','connector_token_index',cidx,'connector_surface',tok->>'surface',
       'reason_code','explicit_subject_not_resolved_in_v1','required_next_layer','Expanded Subject Foundation'
     ));
     continue;
   end if;

   -- First finite verb after the explicit subject within the bounded connector region.
   select (x->>'token_index')::int,x->>'surface' into fidx,fsurf
   from jsonb_array_elements(tokens) x
   where (x->>'token_index')::int>sidx and (x->>'token_index')::int<=boundary
     and x#>>'{pos,selected_grammar_pos}'='verb'
     and x#>>'{morphology,features,VerbForm}'='Fin'
   order by (x->>'token_index')::int limit 1;

   if fidx is null then
     deferred_count:=deferred_count+1;
     deferred:=deferred||jsonb_build_array(jsonb_build_object(
       'status','deferred','connector_token_index',cidx,'connector_surface',tok->>'surface',
       'subject_token_index',sidx,'subject_surface',ssurf,
       'reason_code','finite_predicate_not_resolved_in_connector_region'
     ));
     sidx:=null; ssurf:=null;
     continue;
   end if;

   -- Sentence adverbials in the diagnostic local window: before finite, or immediately postfinite.
   advs:='[]'::jsonb; adv_idx:=null;
   for t2 in
     select value from jsonb_array_elements(tokens)
     where (value->>'token_index')::int>sidx
       and (value->>'token_index')::int<=least(boundary,fidx+1)
     order by (value->>'token_index')::int
   loop
     if exists(select 1 from jsonb_array_elements(coalesce(t2->'lexical_classes','[]'::jsonb)) z where z->>'class_code'='sentence_adverbial') then
       adv_idx:=(t2->>'token_index')::int;
       adv_count:=adv_count+1;
       advs:=advs||jsonb_build_array(jsonb_build_object(
         'token_index',adv_idx,'surface',t2->>'surface','field','midfield_adverbial','role','sentence_adverbial',
         'rule_id',rid_adv,'rule_code',rcode_adv,'reason_code','verified_sentence_adverbial_in_subordinate_core'
       ));
     end if;
   end loop;

   if jsonb_array_length(advs)=0 then
     ro:=jsonb_build_object('branch','B','status','not_applicable_no_midfield_adverbial','rule_id',rid_rel,'rule_code',rcode_rel);
     schema_status:='default_resolved_order_indistinguishable';
   elsif exists(select 1 from jsonb_array_elements(advs) a where (a->>'token_index')::int<fidx) then
     ro:=jsonb_build_object('branch','B','status','satisfied','adverbial_before_finite',true,'rule_id',rid_rel,'rule_code',rcode_rel);
     schema_status:='resolved_by_b_order_evidence'; order_sat:=order_sat+1;
   else
     ro:=jsonb_build_object(
       'branch','B','status','observed_finite_before_adverbial','adverbial_before_finite',false,
       'rule_id',rid_rel,'rule_code',rcode_rel,
       'validation_state','unresolved_possible_schema_a_override','learner_error',false,
       'reason_code','schema_b_default_order_conflict_requires_override_resolution'
     );
     schema_status:='default_with_unresolved_order_conflict'; order_conflict:=order_conflict+1;
   end if;

   span_end:=greatest(fidx,coalesce((select max((a->>'token_index')::int) from jsonb_array_elements(advs) a),fidx));
   select string_agg(x->>'surface',' ' order by (x->>'token_index')::int) into surface_core
   from jsonb_array_elements(tokens) x
   where (x->>'token_index')::int between cidx and span_end and x->>'token_type'<>'punctuation';

   select value into existing from jsonb_array_elements(baseclauses)
   where nullif(value->>'subject_token_index','')::int=sidx and nullif(value->>'finite_token_index','')::int=fidx and value->>'status'='resolved'
   limit 1;
   source_clause_id:=existing->>'id';
   select value into vp from jsonb_array_elements(phrases)
   where value->>'type'='VP' and nullif(value->>'head_token_index','')::int=fidx and value->>'status'='resolved' limit 1;
   source_vp_id:=vp->>'id';

   members:=jsonb_build_array(cidx,sidx);
   for t2 in select value from jsonb_array_elements(advs) order by (value->>'token_index')::int loop
     members:=members||jsonb_build_array((t2->>'token_index')::int);
   end loop;
   if not members @> jsonb_build_array(fidx) then members:=members||jsonb_build_array(fidx); end if;

   csurf:=tok->>'surface';
   fields:=fields||jsonb_build_array(jsonb_build_object(
     'id','scf1:connector:'||cidx,'status','resolved','role','connector_field','field','f',
     'token_index',cidx,'surface',csurf,'effective_lexical_class','subjunction_connector',
     'classification_source',conn->>'classification_source','classification_provenance',coalesce(conn->'provenance',conn->'token_class'),
     'rule_id',rid_conn,'rule_code',rcode_conn,'reason_code','resolved_explicit_subjunction_connector_field'
   ));

   schemas:=schemas||jsonb_build_array(jsonb_build_object(
     'id','scf1:schemaB:'||cidx||':'||sidx||':'||fidx,'status',schema_status,'schema','B',
     'slot_order',jsonb_build_array('f','a1','n','a2','v','V','N','A'),
     'connector_token_index',cidx,'subject_token_index',sidx,'finite_token_index',fidx,
     'midfield_adverbials',advs,'relative_order',ro,
     'rule_id',rid_schema,'rule_code',rcode_schema,'reason_code','explicit_subjunction_subordinate_default_schema_b'
   ));

   clauses:=clauses||jsonb_build_array(jsonb_build_object(
     'id','scf1:finite:'||cidx||':'||sidx||':'||fidx,'status','resolved','clause_type','finite','clause_form','explicit_subjunction_finite_core',
     'surface',surface_core,'span_start',cidx,'span_end',span_end,
     'connector_token_index',cidx,'connector_surface',csurf,'connector_field','f',
     'subject_token_index',sidx,'subject_surface',ssurf,'subject_status','explicit',
     'finite_token_index',fidx,'finite_surface',fsurf,
     'schema','B','schema_status',schema_status,'midfield_adverbials',advs,'relative_order',ro,
     'member_token_indices',members,'source_clause_id',source_clause_id,'source_vp_id',source_vp_id,
     'attachment_state','subordinate_attachment_unresolved','syntactic_function','unresolved',
     'requires_attachment_resolution',true,
     'provenance',jsonb_build_array(
       jsonb_build_object('rule_id',rid_conn,'rule_code',rcode_conn),
       jsonb_build_object('rule_id',rid_schema,'rule_code',rcode_schema),
       jsonb_build_object('connector_classification',conn)
     )
   ));
   resolved_count:=resolved_count+1; b_count:=b_count+1;
   sidx:=null; fidx:=null; ssurf:=null; fsurf:=null; existing:=null; vp:=null;
 end loop;

 return jsonb_build_object(
   'version','subordinate-clause-foundation-v2','status','ready',
   'connector_inventory',public.subordinate_connector_inventory_v2(p_release_code),
   'connector_fields',fields,'clauses',clauses,'schema_models',schemas,'blocked_or_deferred',deferred,
   'summary',jsonb_build_object(
     'connector_count',connector_count,'resolved_clause_count',resolved_count,'deferred_count',deferred_count,
     'schema_b_count',b_count,'midfield_adverbial_count',adv_count,
     'relative_order_b_satisfied_count',order_sat,'relative_order_b_conflict_unresolved_count',order_conflict,
     'attachment_resolved_count',0,'learner_error_claims',0
   )
 );
end;
$function$
