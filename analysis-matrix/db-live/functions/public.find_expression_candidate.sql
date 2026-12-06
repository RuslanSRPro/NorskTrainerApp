-- live definition (pg_get_functiondef), overloads: 1

-- args: p_input text
CREATE OR REPLACE FUNCTION public.find_expression_candidate(p_input text)
 RETURNS TABLE(found boolean, expression_id uuid, lexeme_id uuid, expression text, normalized_expression text, match_type text, confidence numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with normalized as (
    select lower(trim(regexp_replace(p_input, '\\s+', ' ', 'g'))) as q
  )

  select
    true as found,
    e.id as expression_id,
    e.id as lexeme_id,
    coalesce(e.display_form, e.lemma) as expression,
    lower(trim(coalesce(e.normalized_key, e.lemma))) as normalized_expression,
    'exact_expression'::text as match_type,
    1.0::numeric as confidence
  from expression_catalog e, normalized n
  where
    lower(trim(coalesce(e.normalized_key, e.lemma))) = n.q
    or lower(trim(coalesce(e.display_form, e.lemma))) = n.q
  order by confidence desc
  limit 1;
$function$
