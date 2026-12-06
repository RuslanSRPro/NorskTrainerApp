-- live definition (pg_get_functiondef), overloads: 1

-- args: p_batch_id uuid
CREATE OR REPLACE FUNCTION public.grammar_shadow_v2_batch_evaluation_v2_2(p_batch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_batch record;

  v_eval_count integer := 0;
  v_expectation_machine_cases integer := 0;
  v_expectation_pass_cases integer := 0;
  v_expectation_fail_cases integer := 0;

  v_strict_parity integer := 0;

  v_class_counts jsonb := '{}'::jsonb;
  v_label_counts jsonb := '{}'::jsonb;

  v_baseline_avg numeric;
  v_baseline_p50 numeric;
  v_baseline_p95 numeric;

  v_shadow_avg numeric;
  v_shadow_p50 numeric;
  v_shadow_p95 numeric;

  v_expectation_failures jsonb := '[]'::jsonb;
BEGIN
  SELECT
    b.*,
    r.code AS release_code,
    r.status AS release_status
  INTO v_batch
  FROM public.grammar_shadow_v2_batches b
  JOIN public.grammar_runtime_releases r
    ON r.id=b.runtime_release_id
  WHERE b.id=p_batch_id;

  IF v_batch.id IS NULL THEN
    RAISE EXCEPTION
      'Shadow batch % not found',
      p_batch_id;
  END IF;


  SELECT count(*)::integer
  INTO v_eval_count
  FROM public.grammar_shadow_v2_evaluations
  WHERE batch_id=p_batch_id
    AND evaluator_version=
        'grammar-shadow-comparator-v2.2';


  SELECT coalesce(
    jsonb_object_agg(
      classification,
      cnt
    ),
    '{}'::jsonb
  )
  INTO v_class_counts
  FROM (
    SELECT
      classification,
      count(*)::integer AS cnt
    FROM public.grammar_shadow_v2_evaluations
    WHERE batch_id=p_batch_id
      AND evaluator_version=
          'grammar-shadow-comparator-v2.2'
    GROUP BY classification
    ORDER BY classification
  ) q;


  SELECT coalesce(
    jsonb_object_agg(
      label,
      cnt
    ),
    '{}'::jsonb
  )
  INTO v_label_counts
  FROM (
    SELECT
      x.label,
      count(*)::integer AS cnt
    FROM public.grammar_shadow_v2_evaluations e
    CROSS JOIN LATERAL jsonb_array_elements_text(
      coalesce(
        e.labels,
        '[]'::jsonb
      )
    ) x(label)
    WHERE e.batch_id=p_batch_id
      AND e.evaluator_version=
          'grammar-shadow-comparator-v2.2'
    GROUP BY x.label
    ORDER BY x.label
  ) q;


  SELECT
    count(*) FILTER (
      WHERE coalesce(
        (
          expectation_result
          ->>
          'machine_check_count'
        )::integer,
        0
      )>0
    )::integer,

    count(*) FILTER (
      WHERE coalesce(
        (
          expectation_result
          ->>
          'machine_check_count'
        )::integer,
        0
      )>0

      AND coalesce(
        (
          expectation_result
          ->>
          'failed_count'
        )::integer,
        0
      )=0
    )::integer,

    count(*) FILTER (
      WHERE coalesce(
        (
          expectation_result
          ->>
          'failed_count'
        )::integer,
        0
      )>0
    )::integer,

    count(*) FILTER (
      WHERE classification='parity'
    )::integer

  INTO
    v_expectation_machine_cases,
    v_expectation_pass_cases,
    v_expectation_fail_cases,
    v_strict_parity

  FROM public.grammar_shadow_v2_evaluations
  WHERE batch_id=p_batch_id
    AND evaluator_version=
        'grammar-shadow-comparator-v2.2';


  SELECT coalesce(
    jsonb_agg(
      jsonb_build_object(
        'case_code',
          c.case_code,
        'input_text',
          c.input_text,
        'expectation_result',
          e.expectation_result
      )
      ORDER BY c.case_code
    ),
    '[]'::jsonb
  )
  INTO v_expectation_failures
  FROM public.grammar_shadow_v2_evaluations e
  JOIN public.grammar_shadow_v2_comparisons c
    ON c.id=e.comparison_id
  WHERE e.batch_id=p_batch_id
    AND e.evaluator_version=
        'grammar-shadow-comparator-v2.2'
    AND coalesce(
          (
            e.expectation_result
            ->>
            'failed_count'
          )::integer,
          0
        )>0;


  SELECT
    round(avg(baseline_duration_ms)::numeric,2),
    round(
      percentile_cont(0.5)
      WITHIN GROUP(
        ORDER BY baseline_duration_ms
      )::numeric,
      2
    ),
    round(
      percentile_cont(0.95)
      WITHIN GROUP(
        ORDER BY baseline_duration_ms
      )::numeric,
      2
    ),

    round(avg(shadow_duration_ms)::numeric,2),
    round(
      percentile_cont(0.5)
      WITHIN GROUP(
        ORDER BY shadow_duration_ms
      )::numeric,
      2
    ),
    round(
      percentile_cont(0.95)
      WITHIN GROUP(
        ORDER BY shadow_duration_ms
      )::numeric,
      2
    )

  INTO
    v_baseline_avg,
    v_baseline_p50,
    v_baseline_p95,
    v_shadow_avg,
    v_shadow_p50,
    v_shadow_p95

  FROM public.grammar_shadow_v2_comparisons
  WHERE batch_id=p_batch_id
    AND execution_status='completed';


  RETURN jsonb_build_object(
    'batch_id',
      p_batch_id,

    'evaluator_version',
      'grammar-shadow-comparator-v2.2',

    'batch_status',
      v_batch.status,

    'release_code',
      v_batch.release_code,

    'release_status',
      v_batch.release_status,

    'expected_cases',
      v_batch.expected_cases,

    'completed_cases',
      v_batch.completed_cases,

    'execution_errors',
      v_batch.error_cases,

    'evaluated_cases',
      v_eval_count,

    'strict_parity_cases',
      v_strict_parity,

    'classification_counts',
      v_class_counts,

    'label_counts',
      v_label_counts,

    'expectations',
      jsonb_build_object(
        'machine_check_cases',
          v_expectation_machine_cases,

        'passed_cases',
          v_expectation_pass_cases,

        'failed_cases',
          v_expectation_fail_cases,

        'failures',
          v_expectation_failures
      ),

    'latency_ms',
      jsonb_build_object(
        'baseline',
          jsonb_build_object(
            'avg',v_baseline_avg,
            'p50',v_baseline_p50,
            'p95',v_baseline_p95
          ),

        'shadow',
          jsonb_build_object(
            'avg',v_shadow_avg,
            'p50',v_shadow_p50,
            'p95',v_shadow_p95
          )
      )
  );
END;
$function$
