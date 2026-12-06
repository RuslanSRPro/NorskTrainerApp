-- live definition (pg_get_functiondef), overloads: 1

-- args: p_surface text, p_release_code text
CREATE OR REPLACE FUNCTION public.pronoun_case_evidence_v2(p_surface text, p_release_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select coalesce(jsonb_agg(x.ev order by x.ev->>'lemma', x.ev->>'case'), '[]'::jsonb)
  from (
    select jsonb_build_object(
             'surface', lower(p_surface),
             'release_code', p_release_code,
             'lemma', e.lemma,
             'case', c.case_name,
             'strength', case when c.case_name = 'invariant' then 'none_invariant' else 'default_paradigm' end,
             'candidate_id', e.candidate_id,
             'source_pair', e.source_pair
           ) as ev
    from public.grammar_runtime_releases rel
    join public.grammar_runtime_release_pronoun_paradigm_v1 e on e.release_id = rel.id and e.is_enabled
    cross join lateral (
      select 'nominative'::text case_name, e.nominative form where e.nominative <> e.accusative
      union all
      select 'accusative', e.accusative where e.nominative <> e.accusative
      union all
      select 'invariant', e.nominative where e.nominative = e.accusative
    ) c
    where rel.code = p_release_code and c.form = lower(p_surface)
  ) x;
$function$
