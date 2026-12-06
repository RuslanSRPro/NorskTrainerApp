-- live definition (pg_get_functiondef), overloads: 1

-- args: p_batch_id uuid
CREATE OR REPLACE FUNCTION public.materialize_grammar_shadow_v2_evaluations_v2_2(p_batch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_comparison record;
  v_eval jsonb;

  v_evaluated integer := 0;
  v_errors integer := 0;
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM public.grammar_shadow_v2_batches
    WHERE id=p_batch_id
  ) THEN
    RAISE EXCEPTION
      'Shadow batch % not found',
      p_batch_id;
  END IF;

  FOR v_comparison IN
    SELECT id
    FROM public.grammar_shadow_v2_comparisons
    WHERE batch_id=p_batch_id
      AND execution_status='completed'
    ORDER BY created_at,id
  LOOP
    BEGIN
      v_eval :=
        public.evaluate_grammar_shadow_v2_comparison_v2_2(
          v_comparison.id
        );

      INSERT INTO public.grammar_shadow_v2_evaluations(
        comparison_id,
        batch_id,
        case_id,
        evaluator_version,
        classification,
        labels,
        comparison,
        expectation_result,
        evaluation,
        baseline_projection_version,
        shadow_projection_version
      )
      SELECT
        v_comparison.id,
        p_batch_id,
        c.case_id,
        'grammar-shadow-comparator-v2.2',
        v_eval->>'classification',
        coalesce(
          v_eval->'labels',
          '[]'::jsonb
        ),
        coalesce(
          v_eval->'comparison',
          '{}'::jsonb
        ),
        coalesce(
          v_eval->'expectation_result',
          '{}'::jsonb
        ),
        v_eval,
        v_eval->>'baseline_projection_version',
        v_eval->>'shadow_projection_version'
      FROM public.grammar_shadow_v2_comparisons c
      WHERE c.id=v_comparison.id

      ON CONFLICT(
        comparison_id,
        evaluator_version
      )
      DO NOTHING;

      v_evaluated := v_evaluated + 1;

    EXCEPTION
      WHEN OTHERS THEN
        v_errors := v_errors + 1;
    END;
  END LOOP;

  RETURN jsonb_build_object(
    'batch_id',
      p_batch_id,

    'evaluator_version',
      'grammar-shadow-comparator-v2.2',

    'processed',
      v_evaluated,

    'evaluation_errors',
      v_errors,

    'materialized',
      (
        SELECT count(*)
        FROM public.grammar_shadow_v2_evaluations e
        WHERE e.batch_id=p_batch_id
          AND e.evaluator_version=
              'grammar-shadow-comparator-v2.2'
      )
  );
END;
$function$
