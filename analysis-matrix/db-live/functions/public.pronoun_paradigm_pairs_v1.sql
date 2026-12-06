-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.pronoun_paradigm_pairs_v1(p_release_code text)
 RETURNS TABLE(lemma text, nominative text, accusative text, source_candidate_id uuid)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select e.lemma, e.nominative, e.accusative, e.candidate_id
  from public.grammar_runtime_releases rel
  join public.grammar_runtime_release_pronoun_paradigm_v1 e
    on e.release_id = rel.id and e.is_enabled
  where rel.code = p_release_code
  order by e.lemma;
$function$
