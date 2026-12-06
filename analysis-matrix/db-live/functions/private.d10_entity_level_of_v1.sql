-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_entity_level_of_v1(p_id uuid)
 RETURNS private.d10_entity_level_v1
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT (r.v).* FROM (
    SELECT v AS v, 1 AS ord FROM private.d10_entity_level_v1 v WHERE v.expression_id = p_id
    UNION ALL
    SELECT v, 2 FROM private.d10_entity_level_v1 v WHERE v.lexeme_id = p_id
    UNION ALL
    SELECT v, 3 FROM public.expression_catalog x
    JOIN private.d10_entity_level_v1 v ON v.expression_id = x.id
    WHERE x.lexeme_id = p_id
  ) r
  ORDER BY r.ord, (r.v).id
  LIMIT 1
$function$
