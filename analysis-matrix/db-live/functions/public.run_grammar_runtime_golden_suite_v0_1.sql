-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_grammar_runtime_golden_suite_v0_1(p_release_code text DEFAULT 'runtime-proof-v0'::text)
 RETURNS TABLE(run_batch_id uuid, tests integer, passed integer, failed integer, release_status text, active_shadow_rules integer)
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_release public.grammar_runtime_releases%ROWTYPE;
  v_test record;

  v_batch_id uuid := gen_random_uuid();
  v_started_at timestamptz;
  v_actual jsonb;
  v_compare jsonb;
  v_pass boolean;

  v_tests integer := 0;
  v_passed integer := 0;
  v_failed integer := 0;
  v_active integer := 0;
BEGIN
  SELECT *
  INTO v_release
  FROM public.grammar_runtime_releases
  WHERE code=p_release_code
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Runtime release % does not exist',p_release_code;
  END IF;

  IF v_release.status NOT IN ('build','golden') THEN
    RAISE EXCEPTION
      'Golden V0.1 runner accepts release status build/golden, got %',
      v_release.status;
  END IF;

  SELECT count(*)
  INTO v_active
  FROM public.grammar_rules r
  JOIN public.grammar_runtime_release_rules rr ON rr.rule_id=r.id
  WHERE rr.release_id=v_release.id
    AND rr.is_enabled
    AND r.is_active;

  IF v_active<>0 THEN
    RAISE EXCEPTION
      'Proof release contains % active grammar rules; expected 0',
      v_active;
  END IF;


  FOR v_test IN
    SELECT
      gt.*,
      r.code AS rule_code
    FROM public.grammar_golden_tests gt
    JOIN public.grammar_rules r
      ON r.id=gt.grammar_rule_id
    JOIN public.grammar_runtime_release_rules rr
      ON rr.rule_id=r.id
     AND rr.release_id=v_release.id
     AND rr.is_enabled
    WHERE gt.test_layer='runtime_component'
      AND gt.code LIKE 'gt.rt_v1.%'
    ORDER BY gt.code
  LOOP
    v_tests := v_tests + 1;
    v_started_at := clock_timestamp();

    v_actual :=
      public.evaluate_grammar_runtime_rule_v0_1(
        v_test.grammar_rule_id,
        v_test.input_fixture
      );

    v_compare :=
      public.compare_runtime_golden_v0_1(
        v_actual,
        v_test.expected_rule_matches,
        v_test.expected_tokens,
        v_test.expected_dependencies,
        v_test.expected_diagnostics
      );

    v_pass := coalesce((v_compare->>'passed')::boolean,false);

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
      v_release.id,
      v_test.grammar_rule_id,
      'grammar-runtime-evaluator-v0.1',
      'runtime-proof-engine-v0.1',
      v_pass,
      v_test.input_fixture,
      v_actual,
      CASE
        WHEN v_pass THEN '{}'::jsonb
        ELSE v_compare
      END,
      greatest(
        0,
        round(
          extract(
            epoch FROM (clock_timestamp()-v_started_at)
          ) * 1000
        )::integer
      ),
      v_started_at,
      clock_timestamp(),
      v_batch_id
    );

    -- Cache latest result on the test definition.
    UPDATE public.grammar_golden_tests
    SET
      last_result=jsonb_build_object(
        'run_batch_id',v_batch_id,
        'passed',v_pass,
        'evaluator_version','grammar-runtime-evaluator-v0.1',
        'comparison',v_compare
      ),
      last_run_at=clock_timestamp(),
      updated_at=clock_timestamp()
    WHERE id=v_test.id;
  END LOOP;


  IF v_tests<>14 THEN
    RAISE EXCEPTION
      'Golden V0.1 expected exactly 14 proof tests, found %',
      v_tests;
  END IF;

  IF v_passed=14 AND v_failed=0 THEN
    UPDATE public.grammar_runtime_releases
    SET
      status='golden',
      golden_passed_at=clock_timestamp(),
      metadata=coalesce(metadata,'{}'::jsonb)
        || jsonb_build_object(
             'golden_evaluator','grammar-runtime-evaluator-v0.1',
             'golden_batch_id',v_batch_id,
             'golden_tests',14,
             'golden_passed',14
           )
    WHERE id=v_release.id;
  ELSE
    -- Do not permanently fail the release. Keep it in build for remediation.
    UPDATE public.grammar_runtime_releases
    SET
      status='build',
      golden_passed_at=NULL,
      metadata=coalesce(metadata,'{}'::jsonb)
        || jsonb_build_object(
             'last_golden_evaluator','grammar-runtime-evaluator-v0.1',
             'last_golden_batch_id',v_batch_id,
             'last_golden_tests',v_tests,
             'last_golden_passed',v_passed,
             'last_golden_failed',v_failed
           )
    WHERE id=v_release.id;
  END IF;


  SELECT count(*)
  INTO v_active
  FROM public.grammar_rules r
  JOIN public.grammar_runtime_release_rules rr ON rr.rule_id=r.id
  WHERE rr.release_id=v_release.id
    AND rr.is_enabled
    AND r.is_active;

  IF v_active<>0 THEN
    RAISE EXCEPTION
      'Golden runner changed rule activation unexpectedly: active=%',
      v_active;
  END IF;

  RETURN QUERY
  SELECT
    v_batch_id,
    v_tests,
    v_passed,
    v_failed,
    (
      SELECT status
      FROM public.grammar_runtime_releases
      WHERE id=v_release.id
    ),
    v_active;
END;
$function$
