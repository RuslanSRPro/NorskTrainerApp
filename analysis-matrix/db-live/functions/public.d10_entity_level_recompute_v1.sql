-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.d10_entity_level_recompute_v1(p_limit integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE r record; v_n integer := 0; v_offset numeric := private.d10_subtitles_offset_v1();
BEGIN
  FOR r IN SELECT DISTINCT lexeme_id, expression_id FROM private.d10_entity_frequency_v1 LIMIT p_limit LOOP
    PERFORM private.d10_entity_level_compute_v1(r.lexeme_id, r.expression_id, v_offset);
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END $function$
