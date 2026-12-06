-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ids uuid[]
CREATE OR REPLACE FUNCTION public.get_entity_levels_v1(p_ids uuid[])
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT coalesce(jsonb_object_agg(i.id::text, jsonb_build_object('band', v.band, 'zipf', v.zipf,
           'homograph_shared', v.homograph_shared, 'check_needed', v.check_needed)), '{}'::jsonb)
  FROM (SELECT DISTINCT unnest(p_ids[1:500]) AS id) i
  CROSS JOIN LATERAL private.d10_entity_level_of_v1(i.id) v
  WHERE i.id IS NOT NULL AND v.id IS NOT NULL
$function$
