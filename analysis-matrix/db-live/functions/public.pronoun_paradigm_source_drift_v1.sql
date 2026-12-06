-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.pronoun_paradigm_source_drift_v1()
 RETURNS TABLE(release_code text, lemma text, source_pair text, reason text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select rel.code, e.lemma, e.source_pair,
         case when c.id is null then 'candidate_missing'
              when c.status <> 'source_verified' then 'candidate_not_source_verified'
              else 'pair_not_in_statement' end
  from public.grammar_runtime_release_pronoun_paradigm_v1 e
  join public.grammar_runtime_releases rel on rel.id = e.release_id
  left join public.grammar_knowledge_candidates c on c.id = e.candidate_id
  where c.id is null
     or c.status <> 'source_verified'
     or position(e.source_pair in c.statement) = 0;
$function$
