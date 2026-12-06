-- live definition (pg_get_functiondef), overloads: 1

-- args: p_surfaces text[]
CREATE OR REPLACE FUNCTION public.canonical_surface_candidate_batch_v1(p_surfaces text[])
 RETURNS TABLE(normalized_surface text, candidates jsonb)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
begin
  if p_surfaces is null then return; end if;
  if cardinality(p_surfaces) > 1000 then
    raise exception 'canonical_surface_candidate_batch_v1 accepts at most 1000 surfaces';
  end if;

  return query
  with requested as (
    select distinct public.normalize_surface_form(x.surface) as normalized_surface
    from unnest(p_surfaces) as x(surface)
    where x.surface is not null and btrim(x.surface) <> ''
  )
  select
    r.normalized_surface,
    coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'lexeme_id', m.lexeme_id,
          'lemma', m.lemma,
          'source_pos', m.pos,
          'form_types', m.form_types,
          'sources', m.sources,
          'evidence', m.evidence,
          'base_confidence', m.base_confidence,
          'base_priority', m.base_priority,
          'identity_basis', case
            when m.sources @> '["lexemes"]'::jsonb and m.form_types @> '["base"]'::jsonb then 'exact_surface_lexeme'
            when (m.sources ? 'verb_forms' or m.sources ? 'noun_forms' or m.sources ? 'adjective_forms') and m.sources ? 'lexeme_form_variants' then 'mixed_form_evidence'
            when (m.sources ? 'verb_forms' or m.sources ? 'noun_forms' or m.sources ? 'adjective_forms') then 'dedicated_form_table'
            when m.sources ? 'lexeme_form_variants' then 'variant_only'
            else 'unknown' end,
          'identity_strength', case
            when m.sources @> '["lexemes"]'::jsonb and m.form_types @> '["base"]'::jsonb then 'direct_surface_identity'
            when (m.sources ? 'verb_forms' or m.sources ? 'noun_forms' or m.sources ? 'adjective_forms') then 'strong_form_support'
            when m.sources ? 'lexeme_form_variants' then 'tentative_form_mapping'
            else 'unknown' end,
          'requires_sense_validation', case
            when m.sources ? 'lexeme_form_variants'
             and not (m.sources ? 'verb_forms' or m.sources ? 'noun_forms' or m.sources ? 'adjective_forms')
             and not (m.sources @> '["lexemes"]'::jsonb and m.form_types @> '["base"]'::jsonb)
            then true else false end,
          'requires_grammar_pos_evidence', coalesce(nullif(lower(btrim(m.pos)),''),'unknown') = 'unknown'
        ) order by m.base_priority desc, m.lemma, m.pos, m.lexeme_id
      )
      from public.merge_surface_candidates(r.normalized_surface) m
    ), '[]'::jsonb) as candidates
  from requested r
  where r.normalized_surface is not null and btrim(r.normalized_surface) <> ''
  order by r.normalized_surface;
end;
$function$
