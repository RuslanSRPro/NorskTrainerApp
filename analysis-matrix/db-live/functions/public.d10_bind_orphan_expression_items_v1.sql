-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_item_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_bind_orphan_expression_items_v1(p_job_id uuid, p_item_ids uuid[])
 RETURNS integer
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1201-12: the promotion runs as its caller (service_role); this owner-rights entry point is the one it calls
  SELECT private.d10_bind_orphan_expression_items_v1(p_job_id, p_item_ids)
$function$
