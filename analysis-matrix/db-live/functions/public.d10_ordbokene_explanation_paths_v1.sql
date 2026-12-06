-- live definition (pg_get_functiondef), overloads: 1

-- args: p_payload jsonb
CREATE OR REPLACE FUNCTION public.d10_ordbokene_explanation_paths_v1(p_payload jsonb)
 RETURNS TABLE(sense_path text, def_ord integer, txt text)
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_nodes jsonb[] := ARRAY[coalesce(p_payload->'body'->'definitions', '[]'::jsonb)];
  v_paths text[] := ARRAY[''];
  v_node jsonb;
  v_path text;
  v_child jsonb;
  v_parts text[];
  v_text text;
  v_item jsonb;
  v_i integer;
  v_k integer;
  v_defs integer;
  v_seen text[] := '{}';
  v_ord integer := 0;
  v_guard integer := 0;
  v_n integer;
BEGIN
  WHILE coalesce(array_length(v_nodes, 1), 0) > 0 AND v_guard < 2000 LOOP
    v_guard := v_guard + 1;
    v_n := array_length(v_nodes, 1);
    v_node := v_nodes[v_n];
    v_path := v_paths[v_n];
    v_nodes := v_nodes[1:v_n - 1];
    v_paths := v_paths[1:v_n - 1];
    IF jsonb_typeof(v_node) = 'array' THEN
      -- definitions among these siblings are numbered 1, 2, 3 …; a single one keeps the parent's number
      SELECT count(*) INTO v_defs FROM jsonb_array_elements(v_node) e WHERE e->>'type_' = 'definition';
      v_k := v_defs + 1;
      FOR v_i IN REVERSE jsonb_array_length(v_node) - 1 .. 0 LOOP
        v_child := v_node -> v_i;
        IF v_child->>'type_' = 'definition' THEN
          v_k := v_k - 1;
          v_nodes := v_nodes || v_child;
          v_paths := v_paths || CASE WHEN v_defs = 1 THEN v_path
                                     WHEN v_path = '' THEN v_k::text ELSE v_path || '.' || v_k END;
        ELSE
          v_nodes := v_nodes || v_child;
          v_paths := v_paths || v_path;
        END IF;
      END LOOP;
      CONTINUE;
    END IF;
    IF jsonb_typeof(v_node) <> 'object' THEN CONTINUE; END IF;
    IF v_node->>'type_' = 'sub_article' THEN CONTINUE; END IF;
    IF v_node->>'type_' = 'explanation' AND jsonb_typeof(v_node->'content') = 'string' THEN
      v_parts := string_to_array(v_node->>'content', '$');
      v_text := v_parts[1];
      FOR v_i IN 2 .. coalesce(array_length(v_parts, 1), 1) LOOP
        v_item := v_node->'items'->(v_i - 2);
        v_text := v_text || CASE
          WHEN v_item->>'type_' = 'article_ref' THEN coalesce((
            SELECT string_agg(l->>'lemma', ' / ') FROM jsonb_array_elements(coalesce(v_item->'lemmas', '[]'::jsonb)) l
            WHERE coalesce(l->>'lemma', '') <> ''), '')
          WHEN v_item->>'type_' = 'usage' THEN coalesce(v_item->>'text', '')
          WHEN v_item->>'type_' = 'entity' AND v_item->>'id' = 'mots' THEN 'motsatt'
          WHEN v_item->>'type_' = 'entity' AND v_item->>'id' IN ('jf','jfr') THEN 'jf.'
          WHEN v_item->>'type_' = 'entity' AND v_item->>'id' = 'se' THEN 'se'
          ELSE '' END || v_parts[v_i];
      END LOOP;
      v_text := btrim(regexp_replace(v_text, '\\s+', ' ', 'g'));
      IF v_text <> '' AND NOT (v_text = ANY (v_seen)) AND coalesce(array_length(v_seen, 1), 0) < 12 THEN
        v_seen := v_seen || v_text;
        v_ord := v_ord + 1;
        sense_path := v_path; def_ord := v_ord; txt := v_text;
        RETURN NEXT;
      END IF;
      CONTINUE;
    END IF;
    IF v_node->>'type_' = 'example' THEN CONTINUE; END IF;
    v_child := coalesce(v_node->'elements', v_node->'definitions');
    IF v_child IS NOT NULL THEN
      v_nodes := v_nodes || v_child;
      v_paths := v_paths || v_path;
    END IF;
  END LOOP;
END
$function$
