-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_item_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_job_family_item_ids_v1(p_job_id uuid, p_item_ids uuid[])
 RETURNS uuid[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce(array_agg(f.item_id ORDER BY f.item_id),'{}'::uuid[])
  FROM private.d10_job_family_injections_v1 f
  WHERE f.job_id=p_job_id AND f.item_id=ANY(coalesce(p_item_ids,'{}'::uuid[]));
$function$
