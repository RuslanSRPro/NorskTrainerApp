-- live definition (pg_get_functiondef), overloads: 1

-- args: p_input text
CREATE OR REPLACE FUNCTION public.find_local_lexeme_candidate(p_input text)
 RETURNS TABLE(found boolean, lexeme_id uuid, source_table text, match_type text, lemma text, surface_form text, pos text, confidence numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with normalized as (
    select lower(trim(p_input)) as q
  ),

  lexeme_match as (
    select
      true as found,
      l.id as lexeme_id,
      'lexemes'::text as source_table,
      'exact_lemma'::text as match_type,
      l.lemma,
      l.lemma as surface_form,
      l.pos,
      1.0::numeric as confidence
    from lexemes l, normalized n
    where lower(trim(l.lemma)) = n.q
    order by public.d10_homograph_rank_v1(l.id), l.id
    limit 1
  ),

  display_match as (
    select
      true as found,
      l.id as lexeme_id,
      'lexemes'::text as source_table,
      'display_form'::text as match_type,
      l.lemma,
      l.display_form as surface_form,
      l.pos,
      0.95::numeric as confidence
    from lexemes l, normalized n
    where lower(trim(coalesce(l.display_form, ''))) = n.q
    order by public.d10_homograph_rank_v1(l.id), l.id
    limit 1
  ),

  expression_match as (
    select
      true as found,
      e.id as lexeme_id,
      'expression_catalog'::text as source_table,
      'expression'::text as match_type,
      e.lemma,
      coalesce(e.display_form, e.lemma) as surface_form,
      coalesce(e.pos, 'expression') as pos,
      0.92::numeric as confidence
    from expression_catalog e, normalized n
    where lower(trim(e.lemma)) = n.q
       or lower(trim(coalesce(e.display_form, ''))) = n.q
       or lower(trim(coalesce(e.normalized_key, ''))) = n.q
    limit 1
  ),

  form_variant_match as (
    select
      true as found,
      fv.lexeme_id,
      'lexeme_form_variants'::text as source_table,
      'form_variant'::text as match_type,
      l.lemma,
      fv.value as surface_form,
      fv.pos,
      case
        when fv.is_primary then 0.9::numeric
        else 0.82::numeric
      end as confidence
    from lexeme_form_variants fv
    join lexemes l on l.id = fv.lexeme_id
    join normalized n on true
    where lower(trim(coalesce(fv.normalized_value, fv.value))) = n.q
      and fv.is_accepted = true
    order by fv.is_primary desc, fv.confidence desc nulls last, public.d10_homograph_rank_v1(l.id)
    limit 1
  )

  select * from lexeme_match
  union all
  select * from display_match
  union all
  select * from expression_match
  union all
  select * from form_variant_match
  order by confidence desc
  limit 1;
$function$
