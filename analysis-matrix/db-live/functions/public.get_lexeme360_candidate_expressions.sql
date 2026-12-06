-- live definition (pg_get_functiondef), overloads: 1

-- args: p_root_lemma text
CREATE OR REPLACE FUNCTION public.get_lexeme360_candidate_expressions(p_root_lemma text)
 RETURNS TABLE(id uuid, lemma text, expression_subtype text, verification_status text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    ec.id,
    ec.lemma,
    ec.expression_subtype,
    ec.verification_status
  from public.expression_catalog ec
  where ec.root_lemma = lower(trim(regexp_replace(p_root_lemma, '^å\\s+', '', 'i')))
    and ec.lexeme_id is null
    and ec.verification_status = 'candidate'
    and ec.lemma is not null
  order by ec.lemma
  limit 40;
$function$
