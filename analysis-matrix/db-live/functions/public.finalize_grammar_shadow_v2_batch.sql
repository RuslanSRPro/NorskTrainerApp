-- live definition (pg_get_functiondef), overloads: 1

-- args: p_batch_id uuid
CREATE OR REPLACE FUNCTION public.finalize_grammar_shadow_v2_batch(p_batch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_expected integer;
  v_completed integer;
  v_errors integer;
  v_total integer;

  v_raw_counts jsonb;
  v_status text;
  v_previous_status text;

  v_materialize jsonb;
  v_eval_summary jsonb;
BEGIN
  SELECT
    expected_cases,
    status
  INTO
    v_expected,
    v_previous_status
  FROM public.grammar_shadow_v2_batches
  WHERE id=p_batch_id
  FOR UPDATE;

  IF v_expected IS NULL THEN
    RAISE EXCEPTION
      'Shadow V2 batch % not found',
      p_batch_id;
  END IF;


  SELECT
    count(*)::integer,

    count(*) FILTER (
      WHERE execution_status='completed'
    )::integer,

    count(*) FILTER (
      WHERE execution_status='error'
    )::integer

  INTO
    v_total,
    v_completed,
    v_errors

  FROM public.grammar_shadow_v2_comparisons
  WHERE batch_id=p_batch_id;


  SELECT coalesce(
    jsonb_object_agg(
      classification,
      cnt
    ),
    '{}'::jsonb
  )
  INTO v_raw_counts
  FROM (
    SELECT
      classification,
      count(*)::integer AS cnt
    FROM public.grammar_shadow_v2_comparisons
    WHERE batch_id=p_batch_id
      AND execution_status='completed'
      AND classification IS NOT NULL
    GROUP BY classification
  ) q;


  v_status :=
    CASE
      WHEN v_previous_status='reviewed'
           AND v_total>=v_expected
           AND v_errors=0
        THEN 'reviewed'

      WHEN v_errors>0
           AND v_total>=v_expected
        THEN 'failed'

      WHEN v_total>=v_expected
           AND v_completed=v_expected
        THEN 'completed'

      ELSE 'running'
    END;


  -- First persist the current batch execution state so the V2.2
  -- evaluation summary observes the correct status.
  UPDATE public.grammar_shadow_v2_batches
  SET
    status=v_status,

    completed_cases=v_completed,

    error_cases=v_errors,

    -- Keep raw run-time classifications as historical batch field.
    classification_counts=v_raw_counts,

    baseline_version=coalesce(
      baseline_version,
      (
        SELECT baseline_version
        FROM public.grammar_shadow_v2_comparisons
        WHERE batch_id=p_batch_id
          AND baseline_version IS NOT NULL
        ORDER BY created_at DESC
        LIMIT 1
      )
    ),

    finished_at=
      CASE
        WHEN v_status IN (
          'completed',
          'failed',
          'reviewed'
        )
        THEN coalesce(
          finished_at,
          now()
        )
        ELSE NULL
      END,

    updated_at=now()

  WHERE id=p_batch_id;


  -- Versioned evaluation; does not mutate raw comparison evidence.
  v_materialize :=
    public.materialize_grammar_shadow_v2_evaluations_v2_2(
      p_batch_id
    );

  v_eval_summary :=
    public.grammar_shadow_v2_batch_evaluation_v2_2(
      p_batch_id
    );


  -- Store V2.2 evaluation metadata separately from raw run classifications.
  UPDATE public.grammar_shadow_v2_batches
  SET
    metadata=
      coalesce(metadata,'{}'::jsonb)
      ||
      jsonb_build_object(
        'comparator_v2_2',
        v_eval_summary
      ),

    updated_at=now()

  WHERE id=p_batch_id;


  RETURN jsonb_build_object(
    'batch_id',
      p_batch_id,

    'status',
      v_status,

    'expected_cases',
      v_expected,

    'recorded_cases',
      v_total,

    'completed_cases',
      v_completed,

    'error_cases',
      v_errors,

    'remaining_cases',
      greatest(v_expected-v_total,0),

    'raw_classification_counts',
      v_raw_counts,

    'comparator_v2_2',
      v_eval_summary
  );
END;
$function$
