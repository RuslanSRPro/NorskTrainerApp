-- live definition (pg_get_functiondef), overloads: 2

-- args: p_surface_form text
CREATE OR REPLACE FUNCTION public.resolve_surface_form(p_surface_form text)
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, form_type text, grammatical_features jsonb, confidence text, source text)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_norm text;
begin
  v_norm := public.normalize_surface_form(p_surface_form);

  if v_norm is null then
    return;
  end if;

  -- 1. accepted variants first
  return query
  select
    l.id,
    l.lemma,
    coalesce(v.pos, l.pos),
    coalesce(v.form_type, 'variant')::text,
    jsonb_build_object(
      'resolver', 'lexeme_form_variants',
      'variant_type', v.variant_type,
      'is_primary', v.is_primary,
      'is_accepted', v.is_accepted,
      'surface', p_surface_form
    ),
    case
      when v.is_primary = true then 'high'
      when v.is_accepted = true then 'medium'
      else 'low'
    end::text,
    'lexeme_form_variants'::text
  from lexeme_form_variants v
  join lexemes l on l.id = v.lexeme_id
  where (v.normalized_value = v_norm
     or public.normalize_surface_form(v.value) = v_norm)
    and v.is_accepted = true
  order by
    v.is_primary desc,
    v.is_accepted desc,
    v.confidence desc nulls last
  limit 1;

  if found then
    return;
  end if;

  -- 2. verb forms
  return query
  select
    l.id,
    l.lemma,
    'verb'::text,
    case
      when public.normalize_surface_form(v.infinitiv) = v_norm then 'infinitive'
      when public.normalize_surface_form(v.presens) = v_norm then 'present'
      when public.normalize_surface_form(v.preteritum) = v_norm then 'past'
      when public.normalize_surface_form(v.perfektum) = v_norm then 'past_participle'
      else 'verb_form'
    end::text,
    jsonb_build_object(
      'resolver', 'verb_forms',
      'infinitiv', v.infinitiv,
      'presens', v.presens,
      'preteritum', v.preteritum,
      'perfektum', v.perfektum,
      'gruppe', v.gruppe,
      'requires_seg', v.requires_seg,
      'particle', v.particle,
      'surface', p_surface_form
    ),
    'high'::text,
    'verb_forms'::text
  from verb_forms v
  join lexemes l on l.id = v.lexeme_id
  where public.normalize_surface_form(v.infinitiv) = v_norm
     or public.normalize_surface_form(v.presens) = v_norm
     or public.normalize_surface_form(v.preteritum) = v_norm
     or public.normalize_surface_form(v.perfektum) = v_norm
  limit 1;

  if found then
    return;
  end if;

  -- 3. noun forms
  return query
  select
    l.id,
    l.lemma,
    'noun'::text,
    case
      when public.normalize_surface_form(n.ubest_entall) = v_norm then 'singular_indefinite'
      when public.normalize_surface_form(n.best_entall) = v_norm then 'singular_definite'
      when public.normalize_surface_form(n.ubest_flertall) = v_norm then 'plural_indefinite'
      when public.normalize_surface_form(n.best_flertall) = v_norm then 'plural_definite'
      else 'noun_form'
    end::text,
    jsonb_build_object(
      'resolver', 'noun_forms',
      'official_gender', n.official_gender,
      'accepted_articles', n.accepted_articles,
      'preferred_article', n.preferred_article,
      'inflection_class', n.inflection_class,
      'surface', p_surface_form
    ),
    'high'::text,
    'noun_forms'::text
  from noun_forms n
  join lexemes l on l.id = n.lexeme_id
  where public.normalize_surface_form(n.ubest_entall) = v_norm
     or public.normalize_surface_form(n.best_entall) = v_norm
     or public.normalize_surface_form(n.ubest_flertall) = v_norm
     or public.normalize_surface_form(n.best_flertall) = v_norm
  limit 1;

  if found then
    return;
  end if;

  -- 4. adjective forms
  return query
  select
    l.id,
    l.lemma,
    'adjective'::text,
    case
      when public.normalize_surface_form(a.positiv) = v_norm then 'positive'
      when public.normalize_surface_form(a.intetkjonn) = v_norm then 'neuter'
      when public.normalize_surface_form(a.flertall) = v_norm then 'plural_or_definite'
      when public.normalize_surface_form(a.komparativ) = v_norm then 'comparative'
      when public.normalize_surface_form(a.superlativ) = v_norm then 'superlative'
      when public.normalize_surface_form(a.best_superlativ) = v_norm then 'definite_superlative'
      else 'adjective_form'
    end::text,
    jsonb_build_object(
      'resolver', 'adjective_forms',
      'comparison_mode', a.comparison_mode,
      'comparison_status', a.comparison_status,
      'preferred_comparison', a.preferred_comparison,
      'lexical_subtype', a.lexical_subtype,
      'surface', p_surface_form
    ),
    'high'::text,
    'adjective_forms'::text
  from adjective_forms a
  join lexemes l on l.id = a.lexeme_id
  where public.normalize_surface_form(a.positiv) = v_norm
     or public.normalize_surface_form(a.intetkjonn) = v_norm
     or public.normalize_surface_form(a.flertall) = v_norm
     or public.normalize_surface_form(a.komparativ) = v_norm
     or public.normalize_surface_form(a.superlativ) = v_norm
     or public.normalize_surface_form(a.best_superlativ) = v_norm
  limit 1;

  if found then
    return;
  end if;

  -- 5. exact lexeme last
  return query
  select
    l.id,
    l.lemma,
    l.pos,
    'base'::text,
    jsonb_build_object(
      'resolver', 'exact_lexeme',
      'surface', p_surface_form
    ),
    case
      when l.pos is null or l.pos = 'unknown' then 'low'
      else 'high'
    end::text,
    'lexemes'::text
  from lexemes l
  where public.normalize_surface_form(l.lemma) = v_norm
     or public.normalize_surface_form(l.display_form) = v_norm
  order by
    case when l.pos is null or l.pos = 'unknown' then 1 else 0 end,
    l.updated_at desc nulls last
  limit 1;

  return;
end;
$function$

-- args: p_surface_form text, p_prev_token text, p_next_token text, p_preceded_by_infinitive_marker boolean
CREATE OR REPLACE FUNCTION public.resolve_surface_form(p_surface_form text, p_prev_token text DEFAULT NULL::text, p_next_token text DEFAULT NULL::text, p_preceded_by_infinitive_marker boolean DEFAULT false)
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, form_type text, grammatical_features jsonb, confidence text, source text)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_norm text;
  v_prev_norm text;
  v_next_norm text;

  v_variant record;
  v_verb record;
  v_noun record;
  v_adjective record;
  v_adverb record;

  v_verb_is_variant boolean := false;
  v_noun_is_variant boolean := false;
  v_adjective_is_variant boolean := false;
  v_adverb_is_variant boolean := false;

  v_candidate_count int := 0;
  v_next_is_noun boolean := false;
  v_next_is_adjective boolean := false;
  v_prev_is_verb boolean := false;
  v_prev_is_modal boolean := false;
  v_prev_is_subject_pronoun boolean := false;
  v_prev_is_copula boolean := false;

  v_modal_verbs constant text[] := array[
    'må','skal','vil','kan','bør','burde','måtte','skulle','ville','kunne'
  ];

  v_subject_pronouns constant text[] := array[
    'jeg','du','han','hun','den','det','vi','dere','de'
  ];

  v_copula_verbs constant text[] := array[
    'er','var','blir','ble','blitt','synes','syntes','virker','virket','føles','føltes'
  ];
begin
  v_norm := public.normalize_surface_form(p_surface_form);

  if v_norm is null then
    return;
  end if;

  v_prev_norm := case when p_prev_token is not null then public.normalize_surface_form(p_prev_token) else null end;
  v_next_norm := case when p_next_token is not null then public.normalize_surface_form(p_next_token) else null end;

  select
    l.id as lexeme_id, l.lemma,
    case
      when public.normalize_surface_form(v.infinitiv) = v_norm then 'infinitive'
      when public.normalize_surface_form(v.presens) = v_norm then 'present'
      when public.normalize_surface_form(v.preteritum) = v_norm then 'past'
      when public.normalize_surface_form(v.perfektum) = v_norm then 'past_participle'
      else 'verb_form'
    end::text as form_type,
    jsonb_build_object(
      'resolver', 'verb_forms',
      'infinitiv', v.infinitiv, 'presens', v.presens,
      'preteritum', v.preteritum, 'perfektum', v.perfektum,
      'gruppe', v.gruppe, 'requires_seg', v.requires_seg, 'particle', v.particle,
      'surface', p_surface_form
    ) as grammatical_features
  into v_verb
  from verb_forms v
  join lexemes l on l.id = v.lexeme_id
  where public.normalize_surface_form(v.infinitiv) = v_norm
     or public.normalize_surface_form(v.presens) = v_norm
     or public.normalize_surface_form(v.preteritum) = v_norm
     or public.normalize_surface_form(v.perfektum) = v_norm
  limit 1;

  if v_verb.lexeme_id is null then
    select
      l.id as lexeme_id, l.lemma,
      'base'::text as form_type,
      jsonb_build_object(
        'resolver', 'lexemes_verb_fallback',
        'surface', p_surface_form
      ) as grammatical_features
    into v_verb
    from lexemes l
    where l.pos = 'verb'
      and (
        public.normalize_surface_form(l.lemma) = v_norm
        or public.normalize_surface_form(l.display_form) = v_norm
      )
    limit 1;
  end if;

  select
    l.id as lexeme_id, l.lemma,
    case
      when public.normalize_surface_form(n.ubest_entall) = v_norm then 'singular_indefinite'
      when public.normalize_surface_form(n.best_entall) = v_norm then 'singular_definite'
      when public.normalize_surface_form(n.ubest_flertall) = v_norm then 'plural_indefinite'
      when public.normalize_surface_form(n.best_flertall) = v_norm then 'plural_definite'
      else 'noun_form'
    end::text as form_type,
    jsonb_build_object(
      'resolver', 'noun_forms',
      'official_gender', n.official_gender, 'accepted_articles', n.accepted_articles,
      'preferred_article', n.preferred_article, 'inflection_class', n.inflection_class,
      'surface', p_surface_form
    ) as grammatical_features
  into v_noun
  from noun_forms n
  join lexemes l on l.id = n.lexeme_id
  where public.normalize_surface_form(n.ubest_entall) = v_norm
     or public.normalize_surface_form(n.best_entall) = v_norm
     or public.normalize_surface_form(n.ubest_flertall) = v_norm
     or public.normalize_surface_form(n.best_flertall) = v_norm
  limit 1;

  select
    l.id as lexeme_id, l.lemma,
    case
      when public.normalize_surface_form(a.positiv) = v_norm then 'positive'
      when public.normalize_surface_form(a.intetkjonn) = v_norm then 'neuter'
      when public.normalize_surface_form(a.flertall) = v_norm then 'plural_or_definite'
      when public.normalize_surface_form(a.komparativ) = v_norm then 'comparative'
      when public.normalize_surface_form(a.superlativ) = v_norm then 'superlative'
      when public.normalize_surface_form(a.best_superlativ) = v_norm then 'definite_superlative'
      else 'adjective_form'
    end::text as form_type,
    jsonb_build_object(
      'resolver', 'adjective_forms',
      'comparison_mode', a.comparison_mode, 'comparison_status', a.comparison_status,
      'preferred_comparison', a.preferred_comparison, 'lexical_subtype', a.lexical_subtype,
      'surface', p_surface_form
    ) as grammatical_features
  into v_adjective
  from adjective_forms a
  join lexemes l on l.id = a.lexeme_id
  where public.normalize_surface_form(a.positiv) = v_norm
     or public.normalize_surface_form(a.intetkjonn) = v_norm
     or public.normalize_surface_form(a.flertall) = v_norm
     or public.normalize_surface_form(a.komparativ) = v_norm
     or public.normalize_surface_form(a.superlativ) = v_norm
     or public.normalize_surface_form(a.best_superlativ) = v_norm
  limit 1;

  select
    l.id as lexeme_id, l.lemma,
    'base'::text as form_type,
    jsonb_build_object(
      'resolver', 'lexemes_adverb',
      'surface', p_surface_form
    ) as grammatical_features
  into v_adverb
  from lexemes l
  where l.pos = 'adverb'
    and (
      public.normalize_surface_form(l.lemma) = v_norm
      or public.normalize_surface_form(l.display_form) = v_norm
    )
  limit 1;

  v_candidate_count :=
    (case when v_verb.lexeme_id is not null then 1 else 0 end) +
    (case when v_noun.lexeme_id is not null then 1 else 0 end) +
    (case when v_adjective.lexeme_id is not null then 1 else 0 end) +
    (case when v_adverb.lexeme_id is not null then 1 else 0 end);

  select
    l.id as lexeme_id, l.lemma, coalesce(v.pos, l.pos) as pos,
    coalesce(v.form_type, 'variant')::text as form_type,
    jsonb_build_object(
      'resolver', 'lexeme_form_variants',
      'variant_type', v.variant_type,
      'is_primary', v.is_primary,
      'is_accepted', v.is_accepted,
      'surface', p_surface_form
    ) as grammatical_features,
    case
      when v.is_primary = true then 'high'
      when v.is_accepted = true then 'medium'
      else 'low'
    end::text as confidence,
    'lexeme_form_variants'::text as source
  into v_variant
  from lexeme_form_variants v
  join lexemes l on l.id = v.lexeme_id
  where (v.normalized_value = v_norm
     or public.normalize_surface_form(v.value) = v_norm)
    and v.is_accepted = true
  order by
    v.is_primary desc,
    v.is_accepted desc,
    v.confidence desc nulls last
  limit 1;

  if v_variant.lexeme_id is not null then
    if
      (v_variant.pos is distinct from 'verb' and v_verb.lexeme_id is not null) or
      (v_variant.pos is distinct from 'noun' and v_noun.lexeme_id is not null) or
      (v_variant.pos is distinct from 'adjective' and v_adjective.lexeme_id is not null) or
      (v_variant.pos is distinct from 'adverb' and v_adverb.lexeme_id is not null)
    then
      if v_variant.pos = 'verb' and v_verb.lexeme_id is null then
        v_verb := v_variant;
        v_verb_is_variant := true;
      elsif v_variant.pos = 'noun' and v_noun.lexeme_id is null then
        v_noun := v_variant;
        v_noun_is_variant := true;
      elsif v_variant.pos = 'adjective' and v_adjective.lexeme_id is null then
        v_adjective := v_variant;
        v_adjective_is_variant := true;
      elsif v_variant.pos = 'adverb' and v_adverb.lexeme_id is null then
        v_adverb := v_variant;
        v_adverb_is_variant := true;
      end if;

      v_candidate_count :=
        (case when v_verb.lexeme_id is not null then 1 else 0 end) +
        (case when v_noun.lexeme_id is not null then 1 else 0 end) +
        (case when v_adjective.lexeme_id is not null then 1 else 0 end) +
        (case when v_adverb.lexeme_id is not null then 1 else 0 end);
    else
      return query select
        v_variant.lexeme_id, v_variant.lemma, v_variant.pos, v_variant.form_type,
        v_variant.grammatical_features, v_variant.confidence, v_variant.source;
      return;
    end if;
  end if;

  if v_candidate_count = 1 then
    if v_verb.lexeme_id is not null then
      return query select v_verb.lexeme_id, v_verb.lemma, 'verb'::text, v_verb.form_type, v_verb.grammatical_features, 'high'::text,
        (case when v_verb_is_variant then 'lexeme_form_variants' else 'verb_forms' end)::text;
      return;
    elsif v_noun.lexeme_id is not null then
      return query select v_noun.lexeme_id, v_noun.lemma, 'noun'::text, v_noun.form_type, v_noun.grammatical_features, 'high'::text,
        (case when v_noun_is_variant then 'lexeme_form_variants' else 'noun_forms' end)::text;
      return;
    elsif v_adjective.lexeme_id is not null then
      return query select v_adjective.lexeme_id, v_adjective.lemma, 'adjective'::text, v_adjective.form_type, v_adjective.grammatical_features, 'high'::text,
        (case when v_adjective_is_variant then 'lexeme_form_variants' else 'adjective_forms' end)::text;
      return;
    else
      return query select v_adverb.lexeme_id, v_adverb.lemma, 'adverb'::text, v_adverb.form_type, v_adverb.grammatical_features, 'high'::text,
        (case when v_adverb_is_variant then 'lexeme_form_variants' else 'lexemes_adverb' end)::text;
      return;
    end if;
  end if;

  if v_candidate_count > 1 then
    if p_prev_token is null and p_next_token is null then
      if v_verb.lexeme_id is not null then
        return query select v_verb.lexeme_id, v_verb.lemma, 'verb'::text, v_verb.form_type,
          v_verb.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'no_context_all_candidates_returned', 'candidate_count', v_candidate_count),
          'medium'::text, (case when v_verb_is_variant then 'lexeme_form_variants' else 'verb_forms' end)::text;
      end if;
      if v_noun.lexeme_id is not null then
        return query select v_noun.lexeme_id, v_noun.lemma, 'noun'::text, v_noun.form_type,
          v_noun.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'no_context_all_candidates_returned', 'candidate_count', v_candidate_count),
          'medium'::text, (case when v_noun_is_variant then 'lexeme_form_variants' else 'noun_forms' end)::text;
      end if;
      if v_adjective.lexeme_id is not null then
        return query select v_adjective.lexeme_id, v_adjective.lemma, 'adjective'::text, v_adjective.form_type,
          v_adjective.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'no_context_all_candidates_returned', 'candidate_count', v_candidate_count),
          'medium'::text, (case when v_adjective_is_variant then 'lexeme_form_variants' else 'adjective_forms' end)::text;
      end if;
      if v_adverb.lexeme_id is not null then
        return query select v_adverb.lexeme_id, v_adverb.lemma, 'adverb'::text, v_adverb.form_type,
          v_adverb.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'no_context_all_candidates_returned', 'candidate_count', v_candidate_count),
          'medium'::text, (case when v_adverb_is_variant then 'lexeme_form_variants' else 'lexemes_adverb' end)::text;
      end if;
      return;
    end if;

    v_next_is_noun := v_next_norm is not null and exists (
      select 1 from noun_forms n
      where public.normalize_surface_form(n.ubest_entall) = v_next_norm
         or public.normalize_surface_form(n.best_entall) = v_next_norm
         or public.normalize_surface_form(n.ubest_flertall) = v_next_norm
         or public.normalize_surface_form(n.best_flertall) = v_next_norm
    );

    v_next_is_adjective := v_next_norm is not null and exists (
      select 1 from adjective_forms a
      where public.normalize_surface_form(a.positiv) = v_next_norm
         or public.normalize_surface_form(a.intetkjonn) = v_next_norm
         or public.normalize_surface_form(a.flertall) = v_next_norm
         or public.normalize_surface_form(a.komparativ) = v_next_norm
         or public.normalize_surface_form(a.superlativ) = v_next_norm
         or public.normalize_surface_form(a.best_superlativ) = v_next_norm
    );

    v_prev_is_verb := v_prev_norm is not null and exists (
      select 1 from verb_forms v
      where public.normalize_surface_form(v.infinitiv) = v_prev_norm
         or public.normalize_surface_form(v.presens) = v_prev_norm
         or public.normalize_surface_form(v.preteritum) = v_prev_norm
         or public.normalize_surface_form(v.perfektum) = v_prev_norm
    );

    v_prev_is_modal := v_prev_norm is not null and v_prev_norm = any(v_modal_verbs);
    v_prev_is_subject_pronoun := v_prev_norm is not null and v_prev_norm = any(v_subject_pronouns);
    v_prev_is_copula := v_prev_norm is not null and v_prev_norm = any(v_copula_verbs);

    if p_preceded_by_infinitive_marker and v_verb.lexeme_id is not null then
      return query select v_verb.lexeme_id, v_verb.lemma, 'verb'::text, v_verb.form_type,
        v_verb.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'preceded_by_infinitive_marker', 'candidate_count', v_candidate_count),
        'medium'::text, (case when v_verb_is_variant then 'lexeme_form_variants' else 'verb_forms' end)::text;
      return;
    end if;

    if v_prev_is_modal and v_verb.lexeme_id is not null then
      return query select v_verb.lexeme_id, v_verb.lemma, 'verb'::text, v_verb.form_type,
        v_verb.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'preceded_by_modal_verb', 'candidate_count', v_candidate_count),
        'medium'::text, (case when v_verb_is_variant then 'lexeme_form_variants' else 'verb_forms' end)::text;
      return;
    end if;

    if v_prev_is_subject_pronoun and v_verb.lexeme_id is not null then
      return query select v_verb.lexeme_id, v_verb.lemma, 'verb'::text, v_verb.form_type,
        v_verb.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'preceded_by_subject_pronoun', 'candidate_count', v_candidate_count),
        'medium'::text, (case when v_verb_is_variant then 'lexeme_form_variants' else 'verb_forms' end)::text;
      return;
    end if;

    if v_prev_is_copula and v_adjective.lexeme_id is not null then
      return query select v_adjective.lexeme_id, v_adjective.lemma, 'adjective'::text, v_adjective.form_type,
        v_adjective.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'preceded_by_copula_predicative_adjective', 'candidate_count', v_candidate_count),
        'medium'::text, (case when v_adjective_is_variant then 'lexeme_form_variants' else 'adjective_forms' end)::text;
      return;
    end if;

    if v_next_is_noun and v_adjective.lexeme_id is not null then
      return query select v_adjective.lexeme_id, v_adjective.lemma, 'adjective'::text, v_adjective.form_type,
        v_adjective.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'followed_by_noun', 'candidate_count', v_candidate_count),
        'medium'::text, (case when v_adjective_is_variant then 'lexeme_form_variants' else 'adjective_forms' end)::text;
      return;
    end if;

    if v_prev_is_verb and v_adverb.lexeme_id is not null then
      return query select v_adverb.lexeme_id, v_adverb.lemma, 'adverb'::text, v_adverb.form_type,
        v_adverb.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'preceded_by_verb', 'candidate_count', v_candidate_count),
        'medium'::text, (case when v_adverb_is_variant then 'lexeme_form_variants' else 'lexemes_adverb' end)::text;
      return;
    end if;

    if v_next_is_adjective and v_adverb.lexeme_id is not null then
      return query select v_adverb.lexeme_id, v_adverb.lemma, 'adverb'::text, v_adverb.form_type,
        v_adverb.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'followed_by_adjective', 'candidate_count', v_candidate_count),
        'medium'::text, (case when v_adverb_is_variant then 'lexeme_form_variants' else 'lexemes_adverb' end)::text;
      return;
    end if;

    if v_verb.lexeme_id is not null then
      return query select v_verb.lexeme_id, v_verb.lemma, 'verb'::text, v_verb.form_type,
        v_verb.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'no_signal_fallback_to_verb', 'candidate_count', v_candidate_count),
        'low'::text, (case when v_verb_is_variant then 'lexeme_form_variants' else 'verb_forms' end)::text;
      return;
    elsif v_noun.lexeme_id is not null then
      return query select v_noun.lexeme_id, v_noun.lemma, 'noun'::text, v_noun.form_type,
        v_noun.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'no_signal_fallback_to_noun', 'candidate_count', v_candidate_count),
        'low'::text, (case when v_noun_is_variant then 'lexeme_form_variants' else 'noun_forms' end)::text;
      return;
    elsif v_adjective.lexeme_id is not null then
      return query select v_adjective.lexeme_id, v_adjective.lemma, 'adjective'::text, v_adjective.form_type,
        v_adjective.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'no_signal_fallback_to_adjective', 'candidate_count', v_candidate_count),
        'low'::text, (case when v_adjective_is_variant then 'lexeme_form_variants' else 'adjective_forms' end)::text;
      return;
    else
      return query select v_adverb.lexeme_id, v_adverb.lemma, 'adverb'::text, v_adverb.form_type,
        v_adverb.grammatical_features || jsonb_build_object('pos_ambiguous', true, 'disambiguation_rule', 'no_signal_fallback_to_adverb', 'candidate_count', v_candidate_count),
        'low'::text, (case when v_adverb_is_variant then 'lexeme_form_variants' else 'lexemes_adverb' end)::text;
      return;
    end if;
  end if;

  return query
  select
    l.id, l.lemma, l.pos, 'base'::text,
    jsonb_build_object('resolver', 'exact_lexeme', 'surface', p_surface_form),
    case
      when l.pos is null or l.pos = 'unknown' then 'low'
      else 'high'
    end::text,
    'lexemes'::text
  from lexemes l
  where public.normalize_surface_form(l.lemma) = v_norm
     or public.normalize_surface_form(l.display_form) = v_norm
  order by
    case when l.pos is null or l.pos = 'unknown' then 1 else 0 end,
    l.updated_at desc nulls last
  limit 1;

  return;
end;
$function$
