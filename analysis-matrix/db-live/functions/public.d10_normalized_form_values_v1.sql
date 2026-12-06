-- live definition (pg_get_functiondef), overloads: 1

-- args: p_primary text[], p_alternative text[]
CREATE OR REPLACE FUNCTION public.d10_normalized_form_values_v1(p_primary text[], p_alternative text[])
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT coalesce(array_agg(DISTINCT n.value ORDER BY n.value), '{}'::text[])
  FROM unnest(coalesce(p_primary, '{}'::text[]) || coalesce(p_alternative, '{}'::text[])) AS v(raw)
  CROSS JOIN LATERAL (SELECT public.normalize_surface_form(v.raw) AS value) n
  WHERE n.value IS NOT NULL;
$function$
