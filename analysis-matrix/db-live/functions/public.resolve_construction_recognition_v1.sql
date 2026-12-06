-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.resolve_construction_recognition_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_tokens jsonb:=coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb);
  v_morph jsonb:=coalesce(p_analysis#>'{language_graph,morphology_v1}','[]'::jsonb);
  v_constructions jsonb:='[]'::jsonb;
  v_blocked jsonb:='[]'::jsonb;
  v_overlaps jsonb:='[]'::jsonb;
  t jsonb; t2 jsonb; m jsonb; m2 jsonb;
  i integer; n integer:=jsonb_array_length(v_tokens);
  pos1 text; pos2 text; v_candidate_status text; c jsonb;
  modal1 boolean; modal2 boolean; cop1 boolean; auxha1 boolean; auxbli1 boolean;
  forms2 jsonb; pred_types jsonb;
begin
  if not exists(select 1 from public.grammar_runtime_releases r where r.code=p_release_code and r.status in ('build','golden','shadow','canary','active')) then
    raise exception 'Construction Recognition release % not available',p_release_code;
  end if;

  for i in 1..n loop
    t:=public.construction_recognition_item_by_index_v1(v_tokens,i);
    m:=public.construction_recognition_item_by_index_v1(v_morph,i);
    pos1:=public.construction_recognition_refined_pos_v1(p_analysis,i);
    modal1:=public.construction_recognition_token_matches_set_v1(t,p_release_code,'modal_verb');
    cop1:=public.construction_recognition_token_matches_set_v1(t,p_release_code,'copula');
    auxha1:=public.construction_recognition_token_matches_set_v1(t,p_release_code,'auxiliary_ha');
    auxbli1:=public.construction_recognition_token_matches_set_v1(t,p_release_code,'auxiliary_bli');

    if i<n then
      t2:=public.construction_recognition_item_by_index_v1(v_tokens,i+1);
      m2:=public.construction_recognition_item_by_index_v1(v_morph,i+1);
      pos2:=public.construction_recognition_refined_pos_v1(p_analysis,i+1);
      forms2:=public.construction_recognition_morph_forms_v1(m2);

      if modal1 and pos1='verb' and pos2='verb' and public.construction_recognition_morph_has_form_v1(m2,'Inf') then
        c:=jsonb_build_object(
          'id',format('cr1:modal_bare_inf:%s:%s',i,i+1),
          'family','modal_auxiliary_bare_infinitive','status','recognized','span_start',i,'span_end',i+1,
          'member_token_indices',jsonb_build_array(i,i+1),'head_token_index',i,'complement_token_index',i+1,
          'surface',concat_ws(' ',t->>'surface',t2->>'surface'),'requires_resolution',false,
          'evidence',jsonb_build_array(
            jsonb_build_object('type','compiled_lexical_set','set','modal_verb','token_index',i),
            jsonb_build_object('type','refined_pos','token_index',i+1,'pos','verb'),
            jsonb_build_object('type','morphology','token_index',i+1,'VerbForm','Inf')
          ),
          'provenance',jsonb_build_array(
            public.construction_recognition_source_v1(p_release_code,'verb.modal_auxiliary.bare_infinitive'),
            public.construction_recognition_source_v1(p_release_code,'verb.infinitive.bare_after_auxiliary')
          )
        );
        v_constructions:=public.construction_recognition_append_unique_v1(v_constructions,c);
      end if;

      if lower(coalesce(t->>'surface',''))='å' and pos2='verb' and public.construction_recognition_morph_has_form_v1(m2,'Inf') then
        c:=jsonb_build_object(
          'id',format('cr1:marked_inf:%s:%s',i,i+1),
          'family','marked_infinitive','status','recognized','span_start',i,'span_end',i+1,
          'member_token_indices',jsonb_build_array(i,i+1),'marker_token_index',i,'head_token_index',i+1,
          'surface',concat_ws(' ',t->>'surface',t2->>'surface'),'requires_resolution',false,
          'evidence',jsonb_build_array(
            jsonb_build_object('type','surface_marker','token_index',i,'surface','å'),
            jsonb_build_object('type','refined_pos','token_index',i+1,'pos','verb'),
            jsonb_build_object('type','morphology','token_index',i+1,'VerbForm','Inf')
          ),
          'provenance',jsonb_build_array(
            public.construction_recognition_source_v1(p_release_code,'verb.infinitive.marker.aa'),
            public.construction_recognition_source_v1(p_release_code,'verb.infinitive.construction_head')
          )
        );
        v_constructions:=public.construction_recognition_append_unique_v1(v_constructions,c);
      end if;

      if auxha1 and pos1='verb' and pos2='verb'
         and (public.construction_recognition_morph_has_form_v1(m2,'Inf') or public.construction_recognition_morph_has_form_v1(m2,'Part')) then
        c:=jsonb_build_object(
          'id',format('cr1:aux_nonfinite:%s:%s',i,i+1),
          'family','auxiliary_nonfinite_complement','subfamily','ha_nonfinite','status','recognized',
          'span_start',i,'span_end',i+1,'member_token_indices',jsonb_build_array(i,i+1),
          'head_token_index',i,'complement_token_index',i+1,'surface',concat_ws(' ',t->>'surface',t2->>'surface'),
          'requires_resolution',true,
          'evidence',jsonb_build_array(
            jsonb_build_object('type','compiled_lexical_set','set','auxiliary_ha','token_index',i),
            jsonb_build_object('type','refined_pos','token_index',i+1,'pos','verb'),
            jsonb_build_object('type','morphology_forms','token_index',i+1,'forms',forms2)
          ),
          'provenance',jsonb_build_array(public.construction_recognition_source_v1(p_release_code,'verb.auxiliary.complement.nonfinite_main'))
        );
        v_constructions:=public.construction_recognition_append_unique_v1(v_constructions,c);
      end if;

      if cop1 and pos1='verb' then
        pred_types:='[]'::jsonb;
        if pos2 in ('noun','adjective','adverb','preposition','pronoun','determiner') then
          pred_types:=pred_types||jsonb_build_array(pos2);
        else
          if public.construction_recognition_token_has_source_pos_v1(t2,'noun') then pred_types:=pred_types||jsonb_build_array('noun'); end if;
          if public.construction_recognition_token_has_source_pos_v1(t2,'adjective') then pred_types:=pred_types||jsonb_build_array('adjective'); end if;
        end if;
        if jsonb_array_length(pred_types)>0 then
          v_candidate_status:=case when jsonb_array_length(pred_types)=1 then 'recognized' else 'hypothesis' end;
          c:=jsonb_build_object(
            'id',format('cr1:copular_predicative:%s:%s',i,i+1),
            'family','copular_predicative','status',v_candidate_status,'span_start',i,'span_end',i+1,
            'member_token_indices',jsonb_build_array(i,i+1),'copula_token_index',i,'predicative_token_index',i+1,
            'surface',concat_ws(' ',t->>'surface',t2->>'surface'),
            'predicative_type_candidates',pred_types,
            'requires_resolution',(jsonb_array_length(pred_types)>1 or auxbli1),
            'evidence',jsonb_build_array(
              jsonb_build_object('type','compiled_lexical_set','set','copula','token_index',i),
              jsonb_build_object('type','predicative_type_candidates','token_index',i+1,'values',pred_types)
            ),
            'provenance',jsonb_build_array(public.construction_recognition_source_v1(p_release_code,'sentence.predicative.subject.copula.constituent_type_eligibility'))
          );
          v_constructions:=public.construction_recognition_append_unique_v1(v_constructions,c);
        end if;
      end if;

      if auxbli1 and pos1='verb' and pos2<>'verb' and lower(coalesce(t2->>'surface',''))<>'' then
        v_blocked:=v_blocked||jsonb_build_array(jsonb_build_object(
          'family','passive','status','upstream_blocked','span_start',i,'span_end',i+1,
          'reason_code','nonfinite_verb_or_participle_not_available_from_upstream_morphology',
          'member_token_indices',jsonb_build_array(i,i+1),'surface',concat_ws(' ',t->>'surface',t2->>'surface')
        ));
      end if;

      if modal1 and pos1='verb' and pos2 is not null and pos2<>'verb' then
        v_blocked:=v_blocked||jsonb_build_array(jsonb_build_object(
          'family','modal_ellipsis_motion','status','deferred','span_start',i,'span_end',i+1,
          'reason_code','ellipsis_recovery_not_in_construction_recognition_v1',
          'member_token_indices',jsonb_build_array(i,i+1),'surface',concat_ws(' ',t->>'surface',t2->>'surface')
        ));
      end if;

      modal2:=public.construction_recognition_token_matches_set_v1(t2,p_release_code,'modal_verb');
      if modal1 and modal2 and pos1='verb' and pos2='verb' then
        c:=jsonb_build_object(
          'id',format('cr1:modal_chain:%s:%s',i,i+1),'family','modal_auxiliary_chain','status','recognized',
          'span_start',i,'span_end',i+1,'member_token_indices',jsonb_build_array(i,i+1),'surface',concat_ws(' ',t->>'surface',t2->>'surface'),
          'requires_resolution',true,
          'evidence',jsonb_build_array(
            jsonb_build_object('type','compiled_lexical_set','set','modal_verb','token_indices',jsonb_build_array(i,i+1)),
            jsonb_build_object('type','morphology_forms','token_index',i+1,'forms',forms2)
          ),
          'provenance',jsonb_build_array(
            public.construction_recognition_source_v1(p_release_code,'verb.modal_auxiliary.chain'),
            public.construction_recognition_source_v1(p_release_code,'verb.modal_auxiliary.chain.finiteness')
          )
        );
        v_constructions:=public.construction_recognition_append_unique_v1(v_constructions,c);
      end if;
    end if;
  end loop;

  for c in select x from jsonb_array_elements(v_constructions) x loop
    for t in select y from jsonb_array_elements(v_constructions) y
      where y->>'id'<>c->>'id'
        and (y->>'span_start')::integer <= (c->>'span_end')::integer
        and (c->>'span_start')::integer <= (y->>'span_end')::integer
    loop
      if (c->>'id') < (t->>'id') then
        v_overlaps:=v_overlaps||jsonb_build_array(jsonb_build_object(
          'left_id',c->>'id','right_id',t->>'id','relation','overlaps','requires_resolution',true
        ));
      end if;
    end loop;
  end loop;

  return jsonb_build_object(
    'version','construction-recognition-v1','status','ready','constructions',v_constructions,
    'overlaps',v_overlaps,'blocked_events',v_blocked,
    'summary',jsonb_build_object(
      'construction_count',jsonb_array_length(v_constructions),
      'recognized_count',(select count(*) from jsonb_array_elements(v_constructions) x where x->>'status'='recognized'),
      'hypothesis_count',(select count(*) from jsonb_array_elements(v_constructions) x where x->>'status'='hypothesis'),
      'overlap_count',jsonb_array_length(v_overlaps),'blocked_count',jsonb_array_length(v_blocked)
    )
  );
end;
$function$
