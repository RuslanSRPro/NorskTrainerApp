-- live definition (pg_get_functiondef), overloads: 1

-- args: p_surface_form text, p_prev_token text, p_next_token text, p_preceded_by_infinitive_marker boolean
CREATE OR REPLACE FUNCTION public.resolve_surface_form_v2(p_surface_form text, p_prev_token text DEFAULT NULL::text, p_next_token text DEFAULT NULL::text, p_preceded_by_infinitive_marker boolean DEFAULT false)
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, form_types jsonb, sources jsonb, evidence jsonb, base_confidence text, base_priority integer, score integer, trace jsonb, is_ambiguous boolean, candidate_count integer, resolution_status text, resolution_context jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_norm text;
  v_prev_norm text;
  v_next_norm text;
  v_candidate_count integer := 0;
begin
  v_norm := public.normalize_surface_form(
    p_surface_form
  );

  if v_norm is null
     or btrim(v_norm) = ''
  then
    return;
  end if;

  v_prev_norm :=
    case
      when p_prev_token is null
        then null
      else public.normalize_surface_form(
        p_prev_token
      )
    end;

  v_next_norm :=
    case
      when p_next_token is null
        then null
      else public.normalize_surface_form(
        p_next_token
      )
    end;

  select count(*)::integer
  into v_candidate_count
  from public.merge_surface_candidates(
    p_surface_form
  );

  if v_candidate_count = 0 then
    return;
  end if;

  return query
  select
    candidate.lexeme_id,
    candidate.lemma,
    candidate.pos,

    candidate.form_types,
    candidate.sources,
    candidate.evidence,

    candidate.base_confidence,
    candidate.base_priority,

    candidate.score,
    candidate.trace,

    (v_candidate_count > 1)::boolean
      as is_ambiguous,

    v_candidate_count
      as candidate_count,

    case
      when v_candidate_count = 1
        then 'single_candidate'
      else 'ambiguous_unresolved'
    end::text
      as resolution_status,

    jsonb_build_object(
      'surface_form',
        p_surface_form,

      'normalized_surface',
        v_norm,

      'prev_token',
        p_prev_token,

      'normalized_prev_token',
        v_prev_norm,

      'next_token',
        p_next_token,

      'normalized_next_token',
        v_next_norm,

      'preceded_by_infinitive_marker',
        coalesce(
          p_preceded_by_infinitive_marker,
          false
        ),

      'context_applied',
        false,

      'grammar_engine_version',
        null,

      'resolver_version',
        'surface-resolver-v2.0'
    ) as resolution_context

  from public.merge_surface_candidates(
    p_surface_form
  ) candidate

  order by
      candidate.base_priority desc,
      candidate.lemma,
      candidate.pos,
      public.d10_homograph_rank_v1(candidate.lexeme_id),
      candidate.lexeme_id;

end;
$function$
