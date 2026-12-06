-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.build_text_analysis_result(p_job_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_result_id uuid;
  v_result jsonb;
  v_warnings jsonb := '[]'::jsonb;
  v_result_status text;
  v_job_status text;
  v_total int;
  v_done int;
  v_partial int;
  v_failed int;
begin
  select
    status,
    coalesce(total_items, 0),
    coalesce(done_items, 0),
    coalesce(partial_items, 0),
    coalesce(failed_items, 0)
  into v_job_status, v_total, v_done, v_partial, v_failed
  from lexeme_processing_jobs
  where id = p_job_id;

  if v_job_status is null then
    raise exception 'Job not found: %', p_job_id;
  end if;

  if v_total = 0 then
    v_result_status := 'building';
  elsif v_done + v_partial + v_failed >= v_total then
    if v_failed = v_total then
      v_result_status := 'failed';
    elsif v_failed > 0 or v_partial > 0 then
      v_result_status := 'partial_ready';
    else
      v_result_status := 'ready';
    end if;
  elsif v_done + v_partial + v_failed > 0 then
    v_result_status := 'partial_ready';
  else
    v_result_status := 'building';
  end if;

  with item_rows as (
    select
      i.*,

      fe.status as form_status,
      fe.quality as form_quality,
      fe.canonical_form,
      fe.form_type,
      fe.grammatical_features,
      fe.accepted_variants,

      coalesce(lse.semantic_unit_id, ese.semantic_unit_id) as semantic_unit_id,
      coalesce(lse.semantic_confidence, ese.semantic_confidence) as semantic_enrichment_confidence,
      coalesce(lse.review_status, ese.review_status) as semantic_review_status,
      su.canonical_form as canonical_semantic_form,
      su.normalized_form as normalized_semantic_form,
      su.semantic_type,
      su.confidence as semantic_unit_confidence,
      su.trusted as semantic_unit_trusted,

      coalesce(
        jsonb_agg(
          jsonb_build_object(
            'source', sc.source,
            'status', sc.status,
            'quality', sc.quality,
            'found', sc.found,
            'registered_entry', coalesce((sc.evidence->>'registered_entry')::boolean, false),
            'whole_unit_match', coalesce((sc.evidence->>'whole_unit_match')::boolean, false),
            'component_match', coalesce((sc.evidence->>'component_match')::boolean, false),
            'usage_match', coalesce((sc.evidence->>'usage_match')::boolean, false),
            'evidence_label', sc.evidence->>'evidence_label',
            'original_quality', sc.evidence->>'original_quality'
          )
          order by
            case sc.quality
              when 'strong' then 1
              when 'medium' then 2
              when 'weak' then 3
              when 'not_found' then 4
              when 'error' then 5
              else 6
            end,
            sc.source
        ) filter (where sc.id is not null),
        '[]'::jsonb
      ) as sources_summary,

      max(
        case sc.quality
          when 'strong' then 5
          when 'medium' then 4
          when 'weak' then 3
          when 'not_found' then 1
          when 'error' then 0
          else 0
        end
      ) as best_quality_rank,

      count(*) filter (where sc.found = true) as sources_found_count,
      count(*) filter (where sc.quality = 'strong') as strong_sources_count,
      count(*) filter (where sc.quality = 'medium') as medium_sources_count,
      count(*) filter (where sc.quality = 'weak') as weak_sources_count,

      coalesce(
        jsonb_agg(sc.source order by sc.source)
          filter (where sc.found = true and sc.quality in ('strong', 'medium')),
        '[]'::jsonb
      ) as authoritative_sources,

      bool_or(coalesce((sc.evidence->>'registered_entry')::boolean, false)) as has_registered_entry,
      bool_or(coalesce((sc.evidence->>'whole_unit_match')::boolean, false)) as has_whole_unit_match,
      bool_or(coalesce((sc.evidence->>'component_match')::boolean, false)) as has_component_match,
      bool_or(coalesce(sc.found, false)) as any_source_found

    from lexeme_processing_items i
    left join lexeme_source_checks sc on sc.item_id = i.id
    left join lexeme_form_enrichment fe on fe.item_id = i.id
    left join lexeme_semantic_enrichment lse on lse.lexeme_id = i.lexeme_id
    left join expression_semantic_enrichment ese on ese.expression_id = i.expression_id
    left join canonical_semantic_units su on su.id = coalesce(lse.semantic_unit_id, ese.semantic_unit_id)
    where i.job_id = p_job_id
    group by
      i.id,
      fe.status,
      fe.quality,
      fe.canonical_form,
      fe.form_type,
      fe.grammatical_features,
      fe.accepted_variants,
      lse.semantic_unit_id,
      lse.semantic_confidence,
      lse.review_status,
      ese.semantic_unit_id,
      ese.semantic_confidence,
      ese.review_status,
      su.canonical_form,
      su.normalized_form,
      su.semantic_type,
      su.confidence,
      su.trusted
  ),

  item_enriched as (
    select
      ir.*,

      case ir.best_quality_rank
        when 5 then 'strong'
        when 4 then 'medium'
        when 3 then 'weak'
        when 1 then 'not_found'
        else 'unknown'
      end as best_quality,

      (
        select sc2.source
        from lexeme_source_checks sc2
        where sc2.item_id = ir.id
        order by
          case sc2.quality
            when 'strong' then 1
            when 'medium' then 2
            when 'weak' then 3
            when 'not_found' then 4
            when 'error' then 5
            else 6
          end,
          sc2.source
        limit 1
      ) as best_source,

      case
        when ir.strong_sources_count >= 2 then 'high'
        when ir.strong_sources_count >= 1 and ir.medium_sources_count >= 1 then 'high'
        when ir.strong_sources_count = 1 then 'medium'
        when ir.medium_sources_count >= 2 then 'medium'
        when ir.medium_sources_count = 1 or ir.weak_sources_count > 0 then 'low'
        else 'unverified'
      end as verification_confidence,

      case
        when ir.has_registered_entry = true then true
        when ir.has_whole_unit_match = true and ir.best_quality_rank >= 4 then true
        when ir.pos = 'expression' and ir.has_whole_unit_match = true then true
        else false
      end as recommended_for_learning

    from item_rows ir
  )

  select jsonb_build_object(
    'job_id', j.id,
    'job_status', j.status,
    'result_status', v_result_status,
    'total_items', j.total_items,
    'done_items', j.done_items,
    'partial_items', j.partial_items,
    'failed_items', j.failed_items,
    'progress',
      case
        when coalesce(j.total_items, 0) = 0 then 0
        else round(
          ((coalesce(j.done_items, 0) + coalesce(j.partial_items, 0) + coalesce(j.failed_items, 0))::numeric
          / j.total_items::numeric) * 100,
          1
        )
      end,
    'items',
      coalesce(
        jsonb_agg(
          jsonb_build_object(
            'item_id', ie.id,
            'raw_input', ie.raw_input,
            'surface_form', ie.surface_form,
            'normalized_lemma', ie.normalized_lemma,
            'pos', ie.pos,
            'match_type', ie.match_type,
            'status', ie.status,
            'lexeme_id', ie.lexeme_id,
            'expression_id', ie.expression_id,

            'semantic_unit_id', ie.semantic_unit_id,
            'canonical_semantic_form', ie.canonical_semantic_form,
            'normalized_semantic_form', ie.normalized_semantic_form,
            'semantic_type', ie.semantic_type,
            'semantic_unit_confidence', ie.semantic_unit_confidence,
            'semantic_unit_trusted', coalesce(ie.semantic_unit_trusted, false),
            'semantic_review_status', ie.semantic_review_status,
            'semantic_enrichment_confidence', ie.semantic_enrichment_confidence,

            'best_quality', ie.best_quality,
            'best_source', ie.best_source,
            'verification_confidence', ie.verification_confidence,

            'sources_found_count', coalesce(ie.sources_found_count, 0),
            'strong_sources_count', coalesce(ie.strong_sources_count, 0),
            'medium_sources_count', coalesce(ie.medium_sources_count, 0),
            'weak_sources_count', coalesce(ie.weak_sources_count, 0),
            'authoritative_sources', ie.authoritative_sources,

            'registered_entry', coalesce(ie.has_registered_entry, false),
            'whole_unit_match', coalesce(ie.has_whole_unit_match, false),
            'component_match', coalesce(ie.has_component_match, false),
            'any_source_found', coalesce(ie.any_source_found, false),
            'recommended_for_learning', coalesce(ie.recommended_for_learning, false),

            'form_status', ie.form_status,
            'form_quality', ie.form_quality,
            'canonical_form', ie.canonical_form,
            'form_type', ie.form_type,
            'grammatical_features', coalesce(ie.grammatical_features, '{}'::jsonb),
            'accepted_variants', coalesce(ie.accepted_variants, '[]'::jsonb),

            'sources_summary', ie.sources_summary
          )
          order by ie.created_at
        ) filter (where ie.id is not null),
        '[]'::jsonb
      )
  )
  into v_result
  from lexeme_processing_jobs j
  left join item_enriched ie on ie.job_id = j.id
  where j.id = p_job_id
  group by j.id;

  insert into text_analysis_results (
    job_id,
    status,
    result_json,
    warnings,
    updated_at
  )
  values (
    p_job_id,
    v_result_status,
    v_result,
    v_warnings,
    now()
  )
  on conflict (job_id)
  do update set
    status = excluded.status,
    result_json = excluded.result_json,
    warnings = excluded.warnings,
    updated_at = now()
  returning id into v_result_id;

  return v_result_id;
end;
$function$
