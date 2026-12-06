-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_mwe_code text, p_complement_type text
CREATE OR REPLACE FUNCTION public.mwe_predicate_complement_frame_assessment_v1(p_release_code text, p_mwe_code text, p_complement_type text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  facts jsonb;
  lic int;
  exc int;
  sense int;
begin
  facts := public.runtime_constraint_facts_v1(
    p_release_code,
    'predicate_complement_frame',
    'mwe_predicate',
    p_mwe_code,
    'licenses_complement',
    'construction_family',
    p_complement_type
  );

  select
    count(*) filter (where x->>'polarity'='license'),
    count(*) filter (where x->>'polarity'='exclude'),
    count(*) filter (
      where coalesce(x#>'{conditions,source_requires}','[]'::jsonb) @> '["predicate_sense"]'::jsonb
    )
  into lic, exc, sense
  from jsonb_array_elements(facts) x;

  return jsonb_build_object(
    'version','mwe-predicate-complement-frame-assessment-v1',
    'subject_type','mwe_predicate',
    'mwe_code',p_mwe_code,
    'complement_type',p_complement_type,
    'license_count',lic,
    'exclude_count',exc,
    'predicate_sense_required_count',sense,
    'facts',facts,
    'status',case
      when exc>0 then 'excluded'
      when lic=0 then 'no_frame'
      when sense>0 then 'licensed_but_predicate_sense_required'
      else 'licensed'
    end
  );
end;
$function$
