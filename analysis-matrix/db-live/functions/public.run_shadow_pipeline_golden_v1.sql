-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_shadow_pipeline_golden_v1(p_release_code text DEFAULT 'runtime-proof-v0'::text)
 RETURNS TABLE(run_batch_id uuid, tests integer, passed integer, failed integer, active_shadow_rules integer)
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_batch uuid := gen_random_uuid();
  v_test record;
  v_actual jsonb;
  v_expected_lg jsonb;
  v_expected_matches jsonb;
  v_pass boolean;
  v_tests integer := 0;
  v_passed integer := 0;
  v_failed integer := 0;
  v_active integer := 0;
  v_release_id uuid;
  v_started timestamptz;
BEGIN
  SELECT id
  INTO v_release_id
  FROM public.grammar_runtime_releases
  WHERE code=p_release_code
    AND status IN ('golden','shadow','canary','active');

  IF v_release_id IS NULL THEN
    RAISE EXCEPTION
      'Pipeline integration requires a golden-or-later release';
  END IF;

  FOR v_test IN
    SELECT *
    FROM public.grammar_golden_tests
    WHERE code LIKE 'gt.shadow_v1.%'
      AND test_layer='pipeline_integration'
    ORDER BY code
  LOOP
    v_tests := v_tests + 1;
    v_started := clock_timestamp();

    v_actual :=
      public.analyze_text_shadow_runtime_v1(
        v_test.sentence,
        p_release_code
      );

    v_expected_lg := v_test.expected_language_graph;
    v_expected_matches := v_test.expected_rule_matches;

    v_pass :=
      coalesce(v_actual->'language_graph','{}'::jsonb)
        @> v_expected_lg
      AND
      coalesce(v_actual->'rule_matches','[]'::jsonb)
        @> v_expected_matches;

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
      v_test.grammar_rule_id,
      'shadow-pipeline-v1',
      'grammar-shadow-runtime-v1',
      v_pass,
      jsonb_build_object('raw_text',v_test.sentence),
      v_actual,
      CASE
        WHEN v_pass THEN '{}'::jsonb
        ELSE jsonb_build_object(
          'expected_language_graph',v_expected_lg,
          'actual_language_graph',v_actual->'language_graph',
          'expected_rule_matches',v_expected_matches,
          'actual_rule_matches',v_actual->'rule_matches'
        )
      END,
      greatest(
        0,
        round(
          extract(epoch FROM (clock_timestamp()-v_started))*1000
        )::integer
      ),
      v_started,
      clock_timestamp(),
      v_batch
    );

    UPDATE public.grammar_golden_tests
    SET
      last_result=jsonb_build_object(
        'run_batch_id',v_batch,
        'passed',v_pass,
        'evaluator_version','shadow-pipeline-v1'
      ),
      last_run_at=clock_timestamp(),
      updated_at=clock_timestamp()
    WHERE id=v_test.id;
  END LOOP;

  IF v_tests<>4 THEN
    RAISE EXCEPTION
      'Shadow Pipeline V1 expected 4 integration tests; found %',
      v_tests;
  END IF;

  SELECT count(*)
  INTO v_active
  FROM public.grammar_rules
  WHERE code LIKE 'nrg_rt_v1.%'
    AND is_active;

  IF v_active<>0 THEN
    RAISE EXCEPTION
      'Shadow Pipeline V1 must not activate proof rules; active=%',
      v_active;
  END IF;

  RETURN QUERY
  SELECT
    v_batch,
    v_tests,
    v_passed,
    v_failed,
    v_active;
END;
$function$
