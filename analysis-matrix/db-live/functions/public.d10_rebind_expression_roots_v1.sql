-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expression_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_rebind_expression_roots_v1(p_expression_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_group record;
  v_root uuid;
  v_bound integer := 0;
  v_no_card integer := 0;
  v_failed integer := 0;
  v_errors jsonb := '[]'::jsonb;
BEGIN
  FOR v_group IN
    SELECT c.parent_article_id, lower(c.parent_dictionary_code) AS dict,
           min(c.parent_lemma) AS parent_lemma,
           array_agg(DISTINCT c.promoted_expression_id) AS expression_ids
    FROM public.ordbokene_expression_candidates c
    WHERE c.status IN ('promoted', 'duplicate')
      AND c.promoted_expression_id IS NOT NULL
      AND c.parent_article_id > 0
      AND lower(c.parent_dictionary_code) IN ('bm', 'nn')
      AND (p_expression_ids IS NULL OR c.promoted_expression_id = ANY (p_expression_ids))
      AND NOT EXISTS (SELECT 1 FROM private.lexeme360_expression_roots_v1 r
                      WHERE r.expression_id = c.promoted_expression_id)
      AND EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.id = c.promoted_expression_id)
    GROUP BY c.parent_article_id, lower(c.parent_dictionary_code),
             private.normalize_lexeme360_root_v1(c.parent_lemma)
  LOOP
    BEGIN
      v_root := public.bind_lexeme360_expression_roots_batch_v1(
        v_group.expression_ids[1:500], v_group.parent_article_id, v_group.dict, v_group.parent_lemma);
      IF v_root IS NULL THEN
        v_no_card := v_no_card + cardinality(v_group.expression_ids);
      ELSE
        v_bound := v_bound + least(cardinality(v_group.expression_ids), 500);
      END IF;
    EXCEPTION WHEN OTHERS THEN
      v_failed := v_failed + cardinality(v_group.expression_ids);
      IF jsonb_array_length(v_errors) < 10 THEN
        v_errors := v_errors || jsonb_build_object('article', v_group.parent_article_id, 'error', SQLERRM);
      END IF;
    END;
  END LOOP;
  RETURN jsonb_build_object('bound', v_bound, 'no_card_yet', v_no_card, 'failed', v_failed, 'errors', v_errors);
END;
$function$
