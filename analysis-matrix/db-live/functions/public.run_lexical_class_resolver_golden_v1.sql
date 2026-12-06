-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_lexical_class_resolver_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1'::text)
 RETURNS TABLE(run_batch_id uuid, tests integer, passed integer, failed integer, relevant_classes integer, active_nrg_rules integer)
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_release_id uuid;
  v_batch uuid := gen_random_uuid();
  v_test record;

  v_surface_candidates jsonb;
  v_actual_classes jsonb;
  v_actual jsonb;
  v_expected jsonb;
  v_pass boolean;
  v_started timestamptz;

  v_tests integer := 0;
  v_passed integer := 0;
  v_failed integer := 0;
  v_relevant integer := 0;
  v_active integer := 0;
BEGIN
  SELECT id
  INTO v_release_id
  FROM public.grammar_runtime_releases
  WHERE code=p_release_code;

  IF v_release_id IS NULL THEN
    RAISE EXCEPTION
      'Runtime release % not found',
      p_release_code;
  END IF;

  SELECT count(*)
  INTO v_relevant
  FROM public.runtime_release_lexical_class_codes_v1(
    p_release_code
  );

  FOR v_test IN
    SELECT *
    FROM public.grammar_golden_tests
    WHERE code LIKE 'gt.lexical_class_v1.%'
      AND test_layer='runtime_component'
      AND target_phase='lexical_enrichment'
    ORDER BY code
  LOOP
    v_tests := v_tests + 1;
    v_started := clock_timestamp();

    SELECT coalesce(
      jsonb_agg(
        jsonb_build_object(
          'candidate_id',
            'surface:'
            || coalesce(r.lexeme_id::text,'none')
            || ':'
            || coalesce(r.pos,'unknown'),

          'lexeme_id',r.lexeme_id,
          'lemma',r.lemma,
          'source_pos',r.pos,
          'form_types',r.form_types,
          'sources',r.sources,
          'evidence',r.evidence,
          'base_confidence',r.base_confidence,
          'base_priority',r.base_priority
        )
        ORDER BY
          r.base_priority DESC,
          r.lemma,
          r.pos
      ),
      '[]'::jsonb
    )
    INTO v_surface_candidates
    FROM public.resolve_surface_form_v2(
      public.normalize_surface_form(v_test.sentence),
      NULL,
      NULL,
      false
    ) r;

    v_actual_classes :=
      public.resolve_token_grammar_lexical_classes_v1(
        v_test.sentence,
        v_surface_candidates,
        p_release_code
      );

    v_actual :=
      jsonb_build_object(
        'surface',v_test.sentence,
        'surface_candidates',v_surface_candidates,
        'lexical_classes',v_actual_classes
      );

    v_expected :=
      v_test.expected_language_graph;

    v_pass :=
      v_actual @> v_expected;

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
      'lexical-class-resolver-v1',
      'grammar-runtime-infrastructure-v1',

      v_pass,
      jsonb_build_object(
        'surface',v_test.sentence,
        'release_code',p_release_code
      ),
      v_actual,

      CASE
        WHEN v_pass THEN
          '{}'::jsonb
        ELSE
          jsonb_build_object(
            'expected',v_expected,
            'actual',v_actual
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
          'run_batch_id',v_batch,
          'passed',v_pass,
          'evaluator_version',
            'lexical-class-resolver-v1'
        ),
      last_run_at=clock_timestamp(),
      updated_at=clock_timestamp()
    WHERE id=v_test.id;
  END LOOP;

  IF v_tests<>10 THEN
    RAISE EXCEPTION
      'Lexical Class Resolver V1 expected 10 tests, found %',
      v_tests;
  END IF;

  SELECT count(*)
  INTO v_active
  FROM public.grammar_rules
  WHERE code LIKE 'nrg_rt_v1.%'
    AND is_active;

  IF v_active<>0 THEN
    RAISE EXCEPTION
      'Lexical resolver must not activate NRG rules; active=%',
      v_active;
  END IF;

  -- Record infrastructure gate without promoting release status.
  UPDATE public.grammar_runtime_releases
  SET metadata=
    coalesce(metadata,'{}'::jsonb)
    || jsonb_build_object(
         'lexical_class_resolver_version',
           'lexical-class-resolver-v1',
         'lexical_class_resolver_batch_id',
           v_batch,
         'lexical_class_resolver_tests',
           v_tests,
         'lexical_class_resolver_passed',
           v_passed,
         'lexical_class_resolver_failed',
           v_failed
       )
  WHERE id=v_release_id;

  RETURN QUERY
  SELECT
    v_batch,
    v_tests,
    v_passed,
    v_failed,
    v_relevant,
    v_active;
END;
$function$
