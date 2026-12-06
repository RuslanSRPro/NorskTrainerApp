-- live definition (pg_get_functiondef), overloads: 1

-- args: p_results jsonb, p_model text
CREATE OR REPLACE FUNCTION public.d10_expr_noun_core_record_v1(p_results jsonb, p_model text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_n integer;
BEGIN
  INSERT INTO private.d10_expr_noun_core_v1 (expression_id, root_lexeme_id, is_core, confidence, model, decided_at)
  SELECT x.id, x.root_lexeme_id, x.core, x.confidence, p_model, now()
  FROM jsonb_to_recordset(coalesce(p_results, '[]'::jsonb)) AS x(id uuid, root_lexeme_id uuid, core boolean, confidence text)
  WHERE x.id IS NOT NULL AND x.root_lexeme_id IS NOT NULL AND x.core IS NOT NULL
    AND EXISTS (SELECT 1 FROM private.d10_expr_noun_roots_v1(x.id) n WHERE n.root_lexeme_id = x.root_lexeme_id)
  ON CONFLICT (expression_id, root_lexeme_id) DO UPDATE
    SET is_core = excluded.is_core, confidence = excluded.confidence, model = excluded.model, decided_at = now();
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'recorded', v_n);
END $function$
