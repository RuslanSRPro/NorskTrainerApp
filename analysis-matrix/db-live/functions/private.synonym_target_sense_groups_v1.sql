-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article bigint, p_defs jsonb
CREATE OR REPLACE FUNCTION private.synonym_target_sense_groups_v1(p_article bigint, p_defs jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH s AS (SELECT x FROM jsonb_array_elements(private.synonym_target_senses_v1(p_article, p_defs)) x),
  g AS (
    SELECT coalesce(x->>'path', 'n' || (x->>'n')) AS sense, min((x->>'n')::int) AS first_n,
      jsonb_agg(jsonb_build_object('n', (x->>'n')::int, 'text', x->>'text',
        'selectable', NOT ((x->>'text') ~* '^\\s*(brukt\\M|jf\\.|jfr\\.|motsatt\\M|se\\M|i uttrykk\\M)')) ORDER BY (x->>'n')::int) AS definitions,
      (array_agg(x->'examples' ORDER BY (x->>'n')::int))[1] AS examples
    FROM s GROUP BY 1
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('sense', g.sense, 'definitions', g.definitions, 'examples', coalesce(g.examples, '[]'::jsonb))
    ORDER BY g.first_n), '[]'::jsonb) FROM g;
$function$
