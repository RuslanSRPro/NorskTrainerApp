-- live definition (pg_get_functiondef), overloads: 1

-- args: p_payload jsonb
CREATE OR REPLACE FUNCTION public.d10_synonym_target_definitions_v1(p_payload jsonb)
 RETURNS text[]
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_out text[] := '{}';
  v_stack jsonb[] := ARRAY[coalesce(p_payload->'body'->'definitions', '[]'::jsonb)];
  v_node jsonb;
  v_child jsonb;
  v_parts text[];
  v_text text;
  v_item jsonb;
  v_i integer;
  v_guard integer := 0;
BEGIN
  WHILE array_length(v_stack, 1) > 0 AND v_guard < 2000 LOOP
    v_guard := v_guard + 1;
    v_node := v_stack[array_length(v_stack, 1)];
    v_stack := v_stack[1:array_length(v_stack, 1) - 1];
    IF jsonb_typeof(v_node) = 'array' THEN
      -- push in reverse so the first element is visited first
      FOR v_i IN REVERSE jsonb_array_length(v_node) - 1 .. 0 LOOP
        v_stack := v_stack || (v_node -> v_i);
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
      IF v_text <> '' AND NOT (v_text = ANY (v_out)) AND coalesce(array_length(v_out, 1), 0) < 80 THEN
        v_out := v_out || v_text;
      END IF;
      CONTINUE;
    END IF;
    IF v_node->>'type_' = 'example' THEN CONTINUE; END IF;
    v_child := coalesce(v_node->'elements', v_node->'definitions');
    IF v_child IS NOT NULL THEN v_stack := v_stack || v_child; END IF;
  END LOOP;
  RETURN v_out;
END
$function$
