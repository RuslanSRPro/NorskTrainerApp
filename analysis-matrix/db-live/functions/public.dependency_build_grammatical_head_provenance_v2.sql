-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_predicate_kind text
CREATE OR REPLACE FUNCTION public.dependency_build_grammatical_head_provenance_v2(p_release_code text, p_predicate_kind text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select case when p_predicate_kind='nonfinite_infinitive'
  then case when public.dependency_build_source_v2(p_release_code,'verb.infinitive.construction_head')='{}'::jsonb then '[]'::jsonb else jsonb_build_array(public.dependency_build_source_v2(p_release_code,'verb.infinitive.construction_head')) end
  else public.dependency_build_provenance_v2(p_release_code,'grammatical_head_of_predicate')
end;
$function$
