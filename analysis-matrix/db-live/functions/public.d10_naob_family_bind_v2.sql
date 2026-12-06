-- live definition (pg_get_functiondef), overloads: 1

-- args: p_root_lexeme_id uuid, p_slugs text[], p_prune boolean
CREATE OR REPLACE FUNCTION public.d10_naob_family_bind_v2(p_root_lexeme_id uuid, p_slugs text[], p_prune boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_start timestamptz := clock_timestamp();
  v_res jsonb;
  v_n integer := 0;
  v_removed jsonb := '[]'::jsonb;
BEGIN
  v_res := public.d10_naob_family_bind_v1(p_root_lexeme_id, p_slugs);
  IF NOT coalesce(p_prune, false) THEN
    RETURN v_res;
  END IF;

  WITH gone AS (
    DELETE FROM private.lexeme360_expression_roots_v1 b
    WHERE b.root_lexeme_id = p_root_lexeme_id
      AND b.source_kind = 'naob_parent_article'
      AND b.updated_at < v_start
    RETURNING b.*
  ), saved AS (
    INSERT INTO private.d10_naob_bind_prune_backup_v1 (root_lexeme_id, row_data)
    SELECT g.root_lexeme_id, to_jsonb(g) FROM gone g
    RETURNING 1
  )
  SELECT count(*), coalesce(jsonb_agg(coalesce(e.lemma, g.expression_id::text) ORDER BY e.lemma), '[]'::jsonb)
  INTO v_n, v_removed
  FROM gone g
  LEFT JOIN public.expression_catalog e ON e.id = g.expression_id;

  RETURN v_res || jsonb_build_object('pruned', v_n, 'pruned_expressions', v_removed);
END;
$function$
