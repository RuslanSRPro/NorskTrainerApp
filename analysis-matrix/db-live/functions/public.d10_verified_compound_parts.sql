-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_lemma text
CREATE OR REPLACE FUNCTION public.d10_verified_compound_parts(p_lexeme_id uuid, p_lemma text)
 RETURNS text[]
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select array_agg(c.component_surface || coalesce(c.linking_element_after, '') order by c.component_position)
  from public.lexeme_compound_analyses a
  join public.lexeme_compound_components c on c.compound_analysis_id = a.id
  where a.compound_lexeme_id = p_lexeme_id
    and a.status = 'source_verified'
    and a.analysis_type = 'compound'
  group by a.id, a.component_count
  having count(*) = a.component_count
    and count(*) >= 2
    and lower(string_agg(c.component_surface || coalesce(c.linking_element_after, '')
      , '' order by c.component_position)) = lower(trim(p_lemma))
  order by count(*) desc
  limit 1
$function$
