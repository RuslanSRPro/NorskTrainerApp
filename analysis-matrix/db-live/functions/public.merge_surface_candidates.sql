-- live definition (pg_get_functiondef), overloads: 1

-- args: p_surface_form text
CREATE OR REPLACE FUNCTION public.merge_surface_candidates(p_surface_form text)
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, form_types jsonb, sources jsonb, evidence jsonb, base_confidence text, base_priority integer, score integer, trace jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

  with raw as (
    select *
    from public.collect_surface_candidates(p_surface_form)
  ),

  grouped as (
    select
      r.lexeme_id,

      min(r.lemma) as lemma,

      coalesce(
        nullif(r.pos, ''),
        'unknown'
      ) as pos,

      jsonb_agg(
        distinct to_jsonb(r.form_type)
      ) as form_types,

      jsonb_agg(
        distinct to_jsonb(r.source)
      ) as sources,

      jsonb_agg(
        jsonb_build_object(
          'source', r.source,
          'form_type', r.form_type,
          'confidence', r.confidence,
          'match_priority', r.match_priority,
          'grammatical_features', r.grammatical_features
        )
        order by
          r.match_priority desc,
          r.source,
          r.form_type
      ) as evidence,

      case
        when bool_or(r.confidence = 'high') then 'high'
        when bool_or(r.confidence = 'medium') then 'medium'
        else 'low'
      end::text as base_confidence,

      max(r.match_priority)::integer as base_priority

    from raw r

    group by
      r.lexeme_id,
      coalesce(nullif(r.pos, ''), 'unknown')
  )

  select
    g.lexeme_id,
    g.lemma,
    g.pos,
    g.form_types,
    g.sources,
    g.evidence,
    g.base_confidence,
    g.base_priority,

    -- На стадии сбора и объединения Grammar Score всегда равен нулю.
    0::integer as score,

    -- Позже Rule Engine будет добавлять сюда:
    -- rule_id, rule_code, delta, matched_conditions, explanation_key.
    '[]'::jsonb as trace

  from grouped g

  order by
    g.base_priority desc,
    g.lemma,
    g.pos,
    public.d10_homograph_rank_v1(g.lexeme_id),
    g.lexeme_id;

$function$
