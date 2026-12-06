-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sentence jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.build_rule_execution_pilot_v1(p_sentence jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid;
  v_codes jsonb;
  v_code text;
  r record;
  v_trigger_phase text;
  v_evidence jsonb;
  v_v2_evidence jsonb;
  v_declared_actions jsonb;
  v_unsupported_actions jsonb;
  v_consumer text;
  v_consumer_src text;
  v_mode text;
  v_arch_status text;
  v_hardcoded boolean;
  v_reads_actions boolean;
  v_semantic_parity boolean;
  v_rule_audits jsonb:='[]'::jsonb;
  v_sources jsonb;
  v_full int:=0; v_partial int:=0; v_family int:=0; v_legacy int:=0; v_observed int:=0;
begin
  select id,metadata->'pilot_rule_codes' into v_release_id,v_codes
  from public.grammar_runtime_releases where code=p_release_code;
  if v_release_id is null then raise exception 'Runtime release % not found',p_release_code; end if;
  if coalesce(jsonb_typeof(v_codes),'null')<>'array' then v_codes:='[]'::jsonb; end if;

  for v_code in select value from jsonb_array_elements_text(v_codes)
  loop
    select gr.id,gr.code,gr.pattern_type,gr.pattern,gr.actions,gr.parser_actions,gr.result,gr.compiler_version,gr.compile_hash
      into r
    from public.grammar_runtime_release_rules rr
    join public.grammar_rules gr on gr.id=rr.rule_id
    where rr.release_id=v_release_id and rr.is_enabled and gr.code=v_code
    limit 1;

    if r.id is null then
      v_rule_audits:=v_rule_audits||jsonb_build_array(jsonb_build_object('rule_code',v_code,'status','not_observed','reason_code','pilot_rule_not_enabled_in_release'));
      continue;
    end if;

    select min(t.execution_phase) into v_trigger_phase
    from public.grammar_rule_triggers t where t.rule_id=r.id and t.is_active;

    select coalesce(jsonb_agg(distinct a->>'action' order by a->>'action'),'[]'::jsonb)
      into v_declared_actions from jsonb_array_elements(coalesce(r.actions,'[]'::jsonb)) a;

    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'candidate_id',s.candidate_id,'source_section',s.source_section,'verification_status',s.verification_status,'is_primary_source',s.is_primary_source
    )) order by s.is_primary_source desc,s.source_section),'[]'::jsonb)
      into v_sources from public.grammar_rule_sources s where s.grammar_rule_id=r.id;

    v_evidence:='[]'::jsonb; v_v2_evidence:='[]'::jsonb; v_hardcoded:=false; v_reads_actions:=false;

    if r.pattern_type='candidate_constraint' then
      v_consumer:='build_shadow_token_v1';
      select p.prosrc into v_consumer_src from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=v_consumer limit 1;
      v_hardcoded:=position(r.code in coalesce(v_consumer_src,''))>0;
      v_reads_actions:=position('v_rule.actions' in coalesce(v_consumer_src,''))>0;
      select coalesce(jsonb_agg(m),'[]'::jsonb) into v_evidence
      from (
        select jsonb_build_object('token_index',(t->>'token_index')::int,'surface',t->>'surface','match',m) m
        from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,tokens}','[]'::jsonb)) t
        cross join lateral jsonb_array_elements(coalesce(t->'rule_matches','[]'::jsonb)) m
        where m->>'rule_id'=r.id::text
      ) q;
      select coalesce(jsonb_agg(x),'[]'::jsonb) into v_unsupported_actions
      from jsonb_array_elements_text(v_declared_actions) x
      where x not in ('add_candidate_score','protect_candidate','add_interpretation');
      v_semantic_parity:=jsonb_array_length(v_evidence)>0;
      if v_semantic_parity and jsonb_array_length(v_unsupported_actions)=0 and not v_hardcoded and v_reads_actions then
        v_mode:='full_generic'; v_arch_status:='full_generic'; v_full:=v_full+1;
      else
        v_mode:='partial_generic_action_dispatch'; v_arch_status:='partial_generic'; v_partial:=v_partial+1;
      end if;

    elsif r.pattern_type='phrase_pattern' then
      v_consumer:='build_phrase_layer_v1';
      select p.prosrc into v_consumer_src from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=v_consumer limit 1;
      v_hardcoded:=position(r.code in coalesce(v_consumer_src,''))>0;
      v_reads_actions:=position('v_rule.actions' in coalesce(v_consumer_src,''))>0;
      select coalesce(jsonb_agg(e),'[]'::jsonb) into v_evidence
      from (
        select x e from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,phrase_build_v1,resolved_phrases}','[]'::jsonb)) x where x->>'rule_id'=r.id::text
        union all
        select x e from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,phrase_build_v1,phrase_hypotheses}','[]'::jsonb)) x where x->>'rule_id'=r.id::text
      ) q;
      v_unsupported_actions:=v_declared_actions;
      v_semantic_parity:=jsonb_array_length(v_evidence)>0;
      v_mode:='family_pattern_dispatch'; v_arch_status:='family_dispatch'; v_family:=v_family+1;

    elsif r.pattern_type='dependency_pattern' then
      v_consumer:='apply_structural_dependency_bridge_v1';
      select p.prosrc into v_consumer_src from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=v_consumer limit 1;
      v_hardcoded:=position(r.code in coalesce(v_consumer_src,''))>0;
      v_reads_actions:=position('v_rule.actions' in coalesce(v_consumer_src,''))>0;
      select coalesce(jsonb_agg(x),'[]'::jsonb) into v_evidence
      from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,dependencies}','[]'::jsonb)) x
      where x->>'rule_id'=r.id::text;
      select coalesce(jsonb_agg(x),'[]'::jsonb) into v_v2_evidence
      from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,dependency_build_v2,dependencies}','[]'::jsonb)) x
      where x->>'relation'=coalesce(r.pattern->>'relation','subject_of');
      v_unsupported_actions:=v_declared_actions;
      v_semantic_parity:=jsonb_array_length(v_evidence)>0 and jsonb_array_length(v_v2_evidence)>0;
      v_mode:='legacy_rule_specific_bridge'; v_arch_status:='adapter_required'; v_legacy:=v_legacy+1;
    else
      v_consumer:=null; v_consumer_src:=null; v_unsupported_actions:=v_declared_actions; v_semantic_parity:=false; v_mode:='not_observed'; v_arch_status:='not_observed';
    end if;

    if v_semantic_parity then v_observed:=v_observed+1; end if;
    v_rule_audits:=v_rule_audits||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'rule_id',r.id,'rule_code',r.code,'pattern_type',r.pattern_type,'runtime_family',r.result->>'runtime_family',
      'manifest_code',r.pattern->>'manifest_code','runtime_ir_version',r.pattern->>'runtime_ir_version','compiler_version',r.compiler_version,'compile_hash',r.compile_hash,
      'execution_phase',coalesce(v_trigger_phase,case when r.pattern_type='dependency_pattern' then 'dependency_build' end),
      'execution_phase_source',case when v_trigger_phase is null then 'consumer_inferred' else 'grammar_rule_triggers' end,
      'consumer_function',v_consumer,'execution_mode',v_mode,'architecture_status',v_arch_status,
      'consumer_hardcodes_rule_code',v_hardcoded,'consumer_reads_actions',v_reads_actions,
      'declared_actions',v_declared_actions,'unsupported_by_generic_action_dispatch',v_unsupported_actions,
      'semantic_evidence_observed',v_semantic_parity,'canonical_evidence',v_evidence,'canonical_v2_equivalent_evidence',v_v2_evidence,
      'schema_adapter_required',r.pattern_type='dependency_pattern' and v_semantic_parity,
      'schema_adapter_reason',case when r.pattern_type='dependency_pattern' and v_semantic_parity then 'compiled IR targets legacy phrase predicate while Dependency Build V2 targets predicate entity' end,
      'source_provenance',v_sources
    )));
  end loop;

  return jsonb_build_object(
    'version','rule-execution-pilot-v1','release_code',p_release_code,'status',case when jsonb_array_length(v_codes)=0 then 'not_configured' else 'audited' end,
    'rule_audits',v_rule_audits,
    'summary',jsonb_build_object('pilot_rule_count',jsonb_array_length(v_codes),'semantic_evidence_observed_count',v_observed,'full_generic_count',v_full,'partial_generic_count',v_partial,'family_dispatch_count',v_family,'legacy_bridge_count',v_legacy,
      'architecture_closed_for_bulk_activation',v_full=jsonb_array_length(v_codes) and jsonb_array_length(v_codes)>0)
  );
end;
$function$
