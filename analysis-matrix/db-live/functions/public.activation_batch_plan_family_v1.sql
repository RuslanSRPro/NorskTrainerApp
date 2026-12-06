-- live definition (pg_get_functiondef), overloads: 1

-- args: p_program_family text
CREATE OR REPLACE FUNCTION public.activation_batch_plan_family_v1(p_program_family text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','activation-batch-planning-v1',
 'program_family',p_program_family,
 'batches',coalesce(jsonb_agg(x.batch order by (x.batch->>'priority')::int,(x.batch->>'candidate_count')::int desc,x.batch->>'execution_role'),'[]'::jsonb)
)
from (
  select value as batch
  from jsonb_array_elements(public.activation_batch_plan_v1('runtime-structural-v1.24')->'operator_batches')
  where value->>'program_family'=p_program_family
) x
$function$
