-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.build_mwe_predicate_valency_integration_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  base jsonb := coalesce(p_analysis#>'{language_graph,predicate_build_v1}','{}'::jsonb);
  mwe jsonb := coalesce(p_analysis#>'{language_graph,multiword_function_expression_v1}','{}'::jsonb);
  base_preds jsonb := coalesce(base->'predicates','[]'::jsonb);
  canonical_preds jsonb := '[]'::jsonb;
  resolved_mwe jsonb := '[]'::jsonb;
  mwe_hyp jsonb := '[]'::jsonb;
  mwe_blocked jsonb := '[]'::jsonb;
  e jsonb;
  bp jsonb;
  repl jsonb;
  members jsonb;
  profile jsonb;
  start_idx int;
  end_idx int;
  policy text;
  base_id text;
  replaced_ids text[] := array[]::text[];
begin
  if not exists(select 1 from public.grammar_runtime_releases where code=p_release_code) then
    raise exception 'Release % not found', p_release_code;
  end if;

  for e in
    select x
    from jsonb_array_elements(coalesce(mwe->'candidate_expressions','[]'::jsonb)) x
    where x->>'mwe_family'='predicate_expression'
    order by nullif(x->>'start_token_index','')::int, x->>'mwe_code'
  loop
    start_idx := nullif(e->>'start_token_index','')::int;
    end_idx := nullif(e->>'end_token_index','')::int;
    policy := e->>'resolution_policy';
    bp := null;

    select x into bp
    from jsonb_array_elements(base_preds) x
    where x->>'status'='resolved'
      and (
        nullif(x->>'finite_token_index','')::int=start_idx
        or nullif(x->>'lexical_head_token_index','')::int=start_idx
        or nullif(x->>'grammatical_head_token_index','')::int=start_idx
      )
    order by
      case when nullif(x->>'lexical_head_token_index','')::int=start_idx then 0 else 1 end,
      x->>'id'
    limit 1;

    profile := public.mwe_predicate_valency_profile_v1(p_release_code,e->>'mwe_code');

    if bp is null then
      mwe_blocked := mwe_blocked || jsonb_build_array(
        e || jsonb_build_object(
          'status','blocked',
          'reason_code','mwe_predicate_base_predicate_not_resolved',
          'required_capability','predicate_resolution',
          'valency_profile',profile,
          'learner_error',false
        )
      );
      continue;
    end if;

    base_id := bp->>'id';

    if policy='candidate_requires_predicate_sense' then
      mwe_hyp := mwe_hyp || jsonb_build_array(
        jsonb_build_object(
          'id','predmweh1:'||(e->>'mwe_code')||':'||start_idx,
          'status','hypothesis',
          'predicate_kind','multiword_verbal',
          'surface',e->>'surface',
          'span_start',least(coalesce(nullif(bp->>'span_start','')::int,start_idx),start_idx),
          'span_end',greatest(coalesce(nullif(bp->>'span_end','')::int,end_idx),end_idx),
          'finite_token_index',bp->'finite_token_index',
          'grammatical_head_token_index',bp->'grammatical_head_token_index',
          'lexical_head_token_index',bp->'lexical_head_token_index',
          'source_predicate_id',base_id,
          'mwe_expression_id',e->>'id',
          'mwe_code',e->>'mwe_code',
          'functional_identity','unresolved',
          'sequence_identity','resolved',
          'valency_profile',profile,
          'reason_code','predicate_sense_required_by_source',
          'required_capability','predicate_sense_resolution',
          'provenance',coalesce(e->'provenance','[]'::jsonb),
          'learner_error',false
        )
      );
      continue;
    end if;

    if policy<>'candidate_requires_predicate_frame' or coalesce((profile->>'license_count')::int,0)=0 then
      mwe_blocked := mwe_blocked || jsonb_build_array(
        jsonb_build_object(
          'id','predmweb1:'||(e->>'mwe_code')||':'||start_idx,
          'status','blocked',
          'predicate_kind','multiword_verbal',
          'surface',e->>'surface',
          'source_predicate_id',base_id,
          'mwe_expression_id',e->>'id',
          'mwe_code',e->>'mwe_code',
          'valency_profile',profile,
          'reason_code','source_verified_mwe_valency_frame_not_available',
          'required_capability','mwe_predicate_valency_coverage',
          'learner_error',false
        )
      );
      continue;
    end if;

    if base_id = any(replaced_ids) then
      mwe_blocked := mwe_blocked || jsonb_build_array(
        jsonb_build_object(
          'id','predmweb1:overlap:'||(e->>'mwe_code')||':'||start_idx,
          'status','blocked',
          'source_predicate_id',base_id,
          'mwe_expression_id',e->>'id',
          'mwe_code',e->>'mwe_code',
          'reason_code','multiple_mwe_predicate_candidates_same_base_predicate',
          'required_capability','mwe_predicate_conflict_resolution',
          'learner_error',false
        )
      );
      continue;
    end if;

    select coalesce(jsonb_agg(v order by v),'[]'::jsonb)
    into members
    from (
      select distinct (z)::int as v
      from jsonb_array_elements_text(coalesce(bp->'member_token_indices','[]'::jsonb)) z
      union
      select generate_series(start_idx,end_idx)
    ) q;

    repl := bp || jsonb_build_object(
      'id','predmwe1:'||(e->>'mwe_code')||':'||start_idx,
      'status','resolved',
      'predicate_kind','multiword_verbal',
      'surface',e->>'surface',
      'span_start',least(coalesce(nullif(bp->>'span_start','')::int,start_idx),start_idx),
      'span_end',greatest(coalesce(nullif(bp->>'span_end','')::int,end_idx),end_idx),
      'member_token_indices',members,
      'source_predicate_id',base_id,
      'mwe_expression_id',e->>'id',
      'mwe_code',e->>'mwe_code',
      'mwe_head_lemma',e->>'head_lemma',
      'sequence_identity','resolved',
      'functional_identity','resolved',
      'valency_profile',profile,
      'reason_code','source_verified_mwe_predicate_frame_resolved',
      'provenance',coalesce(bp->'provenance','[]'::jsonb) || coalesce(e->'provenance','[]'::jsonb),
      'learner_error',false
    );

    resolved_mwe := resolved_mwe || jsonb_build_array(repl);
    replaced_ids := array_append(replaced_ids,base_id);
  end loop;

  for bp in select x from jsonb_array_elements(base_preds) x order by coalesce(nullif(x->>'span_start','')::int,2147483647), x->>'id'
  loop
    select x into repl
    from jsonb_array_elements(resolved_mwe) x
    where x->>'source_predicate_id'=bp->>'id'
    order by x->>'id'
    limit 1;

    if repl is null then
      canonical_preds := canonical_preds || jsonb_build_array(bp);
    else
      canonical_preds := canonical_preds || jsonb_build_array(repl);
    end if;
    repl := null;
  end loop;

  return jsonb_build_object(
    'version','predicate-build-v1+mwe-valency-integration-v1',
    'status','ready',
    'base_version',base->>'version',
    'predicates',canonical_preds,
    'predicate_hypotheses',coalesce(base->'predicate_hypotheses','[]'::jsonb) || mwe_hyp,
    'blocked_predicates',coalesce(base->'blocked_predicates','[]'::jsonb) || mwe_blocked,
    'mwe_integration',jsonb_build_object(
      'version','mwe-predicate-valency-integration-v1',
      'resolved_mwe_predicates',resolved_mwe,
      'mwe_predicate_hypotheses',mwe_hyp,
      'blocked_mwe_predicates',mwe_blocked,
      'summary',jsonb_build_object(
        'resolved_mwe_predicate_count',jsonb_array_length(resolved_mwe),
        'sense_hypothesis_count',jsonb_array_length(mwe_hyp),
        'blocked_count',jsonb_array_length(mwe_blocked),
        'base_predicate_count',jsonb_array_length(base_preds),
        'canonical_predicate_count',jsonb_array_length(canonical_preds),
        'source_graph_runtime_reads',0,
        'learner_error_claims',0
      )
    ),
    'summary',jsonb_build_object(
      'predicate_count',jsonb_array_length(canonical_preds),
      'hypothesis_count',jsonb_array_length(coalesce(base->'predicate_hypotheses','[]'::jsonb) || mwe_hyp),
      'blocked_count',jsonb_array_length(coalesce(base->'blocked_predicates','[]'::jsonb) || mwe_blocked),
      'finite_count',(select count(*) from jsonb_array_elements(canonical_preds) p where p->>'finiteness'='finite'),
      'nonfinite_count',(select count(*) from jsonb_array_elements(canonical_preds) p where p->>'finiteness'='nonfinite')
    )
  );
end;
$function$
