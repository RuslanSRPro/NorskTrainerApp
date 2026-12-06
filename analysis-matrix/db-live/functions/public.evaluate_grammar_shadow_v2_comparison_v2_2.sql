-- live definition (pg_get_functiondef), overloads: 1

-- args: p_comparison_id uuid
CREATE OR REPLACE FUNCTION public.evaluate_grammar_shadow_v2_comparison_v2_2(p_comparison_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_row record;
  v_comparison jsonb;
  v_expectation jsonb;
  v_labels jsonb;
  v_classification text;
BEGIN
  SELECT
    c.id,
    c.batch_id,
    c.case_id,
    c.case_code,
    c.input_text,
    c.execution_status,
    c.baseline_projection,
    c.shadow_projection,
    coalesce(k.expectations,'{}'::jsonb) AS expectations
  INTO v_row
  FROM public.grammar_shadow_v2_comparisons c
  LEFT JOIN public.grammar_shadow_v2_corpus_cases k
    ON k.id=c.case_id
  WHERE c.id=p_comparison_id;

  IF v_row.id IS NULL THEN
    RAISE EXCEPTION
      'Shadow comparison % not found',
      p_comparison_id;
  END IF;

  IF v_row.execution_status<>'completed' THEN
    RETURN jsonb_build_object(
      'evaluator_version',
        'grammar-shadow-comparator-v2.2',
      'comparison_id',
        p_comparison_id,
      'case_code',
        v_row.case_code,
      'execution_status',
        v_row.execution_status,
      'classification',
        'execution_error',
      'labels',
        jsonb_build_array('execution_error'),
      'expectation_result',
        '{}'::jsonb
    );
  END IF;

  v_comparison :=
    public.compare_grammar_shadow_v2(
      v_row.baseline_projection,
      v_row.shadow_projection
    );

  v_expectation :=
    public.evaluate_grammar_shadow_v2_expectations(
      v_row.expectations,
      v_row.shadow_projection,
      v_comparison
    );

  v_labels :=
    coalesce(
      v_comparison->'labels',
      '[]'::jsonb
    );

  v_classification :=
    v_comparison->>'classification';

  -- Expectation failure is a first-class evaluation signal.
  IF coalesce(
       (
         v_expectation
         ->>
         'failed_count'
       )::integer,
       0
     )>0
  THEN
    IF NOT (
      v_labels
      @>
      '["expectation_failure"]'::jsonb
    )
    THEN
      v_labels :=
        v_labels
        ||
        jsonb_build_array(
          'expectation_failure'
        );
    END IF;

    IF jsonb_array_length(v_labels)=1 THEN
      v_classification :=
        v_labels->>0;
    ELSE
      v_classification :=
        'mixed_review';
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'evaluator_version',
      'grammar-shadow-comparator-v2.2',

    'comparison_id',
      v_row.id,

    'batch_id',
      v_row.batch_id,

    'case_id',
      v_row.case_id,

    'case_code',
      v_row.case_code,

    'input_text',
      v_row.input_text,

    'classification',
      v_classification,

    'labels',
      v_labels,

    'comparison',
      v_comparison,

    'expectation_result',
      v_expectation,

    'baseline_projection_version',
      v_row.baseline_projection
      ->>
      'projection_version',

    'shadow_projection_version',
      v_row.shadow_projection
      ->>
      'projection_version'
  );
END;
$function$
