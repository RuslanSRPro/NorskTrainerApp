-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_mwe_code text
CREATE OR REPLACE FUNCTION public.mwe_predicate_valency_profile_v1(p_release_code text, p_mwe_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  facts jsonb;
  licenses jsonb;
  excludes jsonb;
  sense_required boolean;
begin
  facts := public.runtime_constraint_facts_v1(
    p_release_code,
    'predicate_complement_frame',
    'mwe_predicate',
    p_mwe_code,
    'licenses_complement',
    'construction_family',
    null
  );

  select
    coalesce(jsonb_agg(to_jsonb(x->>'object_key') order by x->>'object_key') filter (where x->>'polarity'='license'),'[]'::jsonb),
    coalesce(jsonb_agg(to_jsonb(x->>'object_key') order by x->>'object_key') filter (where x->>'polarity'='exclude'),'[]'::jsonb),
    coalesce(bool_or(coalesce(x#>'{conditions,source_requires}','[]'::jsonb) @> '["predicate_sense"]'::jsonb),false)
  into licenses, excludes, sense_required
  from jsonb_array_elements(facts) x;

  return jsonb_build_object(
    'version','mwe-predicate-valency-profile-v1',
    'mwe_code',p_mwe_code,
    'subject_type','mwe_predicate',
    'licenses',licenses,
    'excludes',excludes,
    'license_count',jsonb_array_length(licenses),
    'exclude_count',jsonb_array_length(excludes),
    'predicate_sense_required',sense_required,
    'facts',facts
  );
end;
$function$
