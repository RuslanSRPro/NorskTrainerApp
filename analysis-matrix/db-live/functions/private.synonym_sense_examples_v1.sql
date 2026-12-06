-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article bigint, p_path text
CREATE OR REPLACE FUNCTION private.synonym_sense_examples_v1(p_article bigint, p_path text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE payload jsonb; nodes jsonb[]; paths text[] := ARRAY['']; node jsonb; child jsonb; path text; d integer; k integer;
  i integer; n integer; guard integer := 0; examples jsonb;
BEGIN
  SELECT a.payload INTO payload FROM public.ordbokene_article_cache a
  WHERE a.article_id = p_article AND lower(a.dictionary_code) = 'bm' ORDER BY a.updated_at DESC LIMIT 1;
  IF payload IS NULL THEN RETURN '[]'::jsonb; END IF;
  nodes := ARRAY[coalesce(payload->'body'->'definitions', '[]'::jsonb)];
  WHILE coalesce(array_length(nodes, 1), 0) > 0 AND guard < 4000 LOOP
    guard := guard + 1; n := array_length(nodes, 1); node := nodes[n]; path := paths[n];
    nodes := nodes[1:n-1]; paths := paths[1:n-1];
    IF jsonb_typeof(node) = 'array' THEN
      SELECT count(*) INTO d FROM jsonb_array_elements(node) e WHERE e->>'type_' = 'definition'; k := d + 1;
      FOR i IN REVERSE jsonb_array_length(node) - 1 .. 0 LOOP
        child := node->i;
        IF child->>'type_' = 'definition' THEN
          k := k - 1; nodes := nodes || child;
          paths := paths || CASE WHEN d = 1 THEN path WHEN path = '' THEN k::text ELSE path || '.' || k END;
        ELSE nodes := nodes || child; paths := paths || path; END IF;
      END LOOP;
      CONTINUE;
    END IF;
    IF jsonb_typeof(node) <> 'object' OR node->>'type_' IN ('sub_article', 'example') THEN CONTINUE; END IF;
    IF node->>'type_' = 'definition' AND path = coalesce(p_path, '') THEN
      SELECT coalesce(jsonb_agg(q.txt ORDER BY q.ord), '[]'::jsonb) INTO examples FROM (
        SELECT private.synonym_render_quote_v1(e->'quote') txt, ord
        FROM jsonb_array_elements(coalesce(node->'elements', '[]'::jsonb)) WITH ORDINALITY a(e, ord)
        WHERE e->>'type_' = 'example' AND nullif(e->'quote'->>'content', '') IS NOT NULL
          AND private.synonym_render_quote_v1(e->'quote') IS NOT NULL ORDER BY ord LIMIT 6) q;
      RETURN examples;
    END IF;
    child := coalesce(node->'elements', node->'definitions');
    IF child IS NOT NULL THEN nodes := nodes || child; paths := paths || path; END IF;
  END LOOP;
  RETURN '[]'::jsonb;
END
$function$
