-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_structural_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1'::text)
 RETURNS TABLE(run_batch_id uuid, tests integer, passed integer, failed integer, lexical_gate_passed integer, proof_gate_passed integer, release_status text, active_nrg_rules integer)
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_release_id uuid;
  v_release_status text;

  v_batch uuid := gen_random_uuid();

  v_test record;
  v_actual jsonb;
  v_pass boolean;
  v_started timestamptz;

  v_tests integer := 0;
  v_passed integer := 0;
  v_failed integer := 0;

  v_lexical_pass integer := 0;
  v_proof_pass integer := 0;
  v_active integer := 0;
BEGIN
  SELECT id,status
  INTO v_release_id,v_release_status
  FROM public.grammar_runtime_releases
  WHERE code=p_release_code
  FOR UPDATE;

  IF v_release_id IS NULL THEN
    RAISE EXCEPTION
      'Runtime release % not found',
      p_release_code;
  END IF;

  IF v_release_status NOT IN ('build','golden') THEN
    RAISE EXCEPTION
      'Structural Golden accepts build/golden release, got %',
      v_release_status;
  END IF;


  -- Latest lexical resolver gate must be 10/10.
  WITH latest AS (
    SELECT gr.run_batch_id
    FROM public.grammar_golden_test_runs gr
    WHERE gr.evaluator_version=
      'lexical-class-resolver-v1'
      AND gr.runtime_release_id=v_release_id
    ORDER BY gr.created_at DESC
    LIMIT 1
  )
  SELECT count(*)
  INTO v_lexical_pass
  FROM public.grammar_golden_test_runs r
  JOIN latest l
    ON l.run_batch_id=r.run_batch_id
  WHERE r.passed;

  IF v_lexical_pass<>10 THEN
    RAISE EXCEPTION
      'Structural Golden requires lexical resolver 10/10; latest passed=%',
      v_lexical_pass;
  END IF;


  -- Existing proof component gate: require a clean 14/14 batch.
  -- It can come from the already-golden proof release.
  WITH batches AS (
    SELECT
      gr.run_batch_id,
      count(*) AS total,
      count(*) FILTER (WHERE gr.passed) AS passed_count
    FROM public.grammar_golden_test_runs gr
    WHERE gr.evaluator_version=
      'grammar-runtime-evaluator-v0.1'
    GROUP BY gr.run_batch_id
  )
  SELECT max(b.passed_count)
  INTO v_proof_pass
  FROM batches b
  WHERE b.total=14
    AND b.passed_count=14;

  IF coalesce(v_proof_pass,0)<>14 THEN
    RAISE EXCEPTION
      'Structural Golden requires an existing clean proof batch 14/14';
  END IF;


  FOR v_test IN
    SELECT *
    FROM public.grammar_golden_tests
    WHERE code LIKE 'gt.structural_v1.%'
      AND test_layer='pipeline_integration'
    ORDER BY code
  LOOP
    v_tests := v_tests + 1;
    v_started := clock_timestamp();

    v_actual :=
      public.analyze_text_structural_shadow_v1(
        v_test.sentence,
        p_release_code
      );

    v_pass :=
      coalesce(
        v_actual->'language_graph',
        '{}'::jsonb
      )
      @>
      v_test.expected_language_graph

      AND

      coalesce(
        v_actual->'diagnostics',
        '[]'::jsonb
      )
      =
      v_test.expected_diagnostics;

    IF v_pass THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    INSERT INTO public.grammar_golden_test_runs(
      golden_test_id,
      runtime_release_id,
      grammar_rule_id,

      evaluator_version,
      engine_version,

      passed,

      input_snapshot,
      actual_result,
      diff,

      duration_ms,
      started_at,
      finished_at,
      run_batch_id
    )
    VALUES(
      v_test.id,
      v_release_id,
      NULL,

      'structural-golden-v1',
      'grammar-structural-shadow-v1',

      v_pass,

      jsonb_build_object(
        'raw_text',
          v_test.sentence,

        'release_code',
          p_release_code
      ),

      v_actual,

      CASE
        WHEN v_pass THEN
          '{}'::jsonb

        ELSE
          jsonb_build_object(
            'expected_language_graph',
              v_test.expected_language_graph,

            'actual_language_graph',
              v_actual->'language_graph',

            'expected_diagnostics',
              v_test.expected_diagnostics,

            'actual_diagnostics',
              v_actual->'diagnostics'
          )
      END,

      greatest(
        0,
        round(
          extract(
            epoch FROM (
              clock_timestamp()-v_started
            )
          ) * 1000
        )::integer
      ),

      v_started,
      clock_timestamp(),
      v_batch
    );

    UPDATE public.grammar_golden_tests
    SET
      last_result=
        jsonb_build_object(
          'run_batch_id',
            v_batch,

          'passed',
            v_pass,

          'evaluator_version',
            'structural-golden-v1'
        ),

      last_run_at=
        clock_timestamp(),

      updated_at=
        clock_timestamp()

    WHERE id=v_test.id;
  END LOOP;


  IF v_tests<>12 THEN
    RAISE EXCEPTION
      'Structural Golden V1 expected 12 tests, got %',
      v_tests;
  END IF;


  SELECT count(*)
  INTO v_active
  FROM public.grammar_rules
  WHERE code LIKE 'nrg_rt_v1.%'
    AND is_active;

  IF v_active<>0 THEN
    RAISE EXCEPTION
      'Structural Golden must not activate NRG rules; active=%',
      v_active;
  END IF;


  IF v_passed=12
     AND v_failed=0
     AND v_lexical_pass=10
     AND v_proof_pass=14
  THEN
    UPDATE public.grammar_runtime_releases
    SET
      status='golden',
      golden_passed_at=clock_timestamp(),

      metadata=
        coalesce(metadata,'{}'::jsonb)
        || jsonb_build_object(
             'structural_golden_version',
               'structural-golden-v1',

             'structural_golden_batch_id',
               v_batch,

             'structural_golden_tests',
               12,

             'structural_golden_passed',
               12,

             'lexical_gate_passed',
               10,

             'proof_gate_passed',
               14,

             'morphology_contract',
               'morph-normalizer-v1.1'
           )

    WHERE id=v_release_id;

  ELSE
    UPDATE public.grammar_runtime_releases
    SET
      status='build',
      golden_passed_at=NULL,

      metadata=
        coalesce(metadata,'{}'::jsonb)
        || jsonb_build_object(
             'last_structural_golden_batch_id',
               v_batch,

             'last_structural_golden_tests',
               v_tests,

             'last_structural_golden_passed',
               v_passed,

             'last_structural_golden_failed',
               v_failed
           )

    WHERE id=v_release_id;
  END IF;


  RETURN QUERY
  SELECT
    v_batch,

    v_tests,
    v_passed,
    v_failed,

    v_lexical_pass,
    v_proof_pass,

    (
      SELECT rel.status
      FROM public.grammar_runtime_releases rel
      WHERE rel.id=v_release_id
    ),

    v_active;
END;
$function$
