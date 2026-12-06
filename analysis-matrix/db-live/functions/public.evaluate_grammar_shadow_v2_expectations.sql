-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expectations jsonb, p_shadow_projection jsonb, p_comparison jsonb
CREATE OR REPLACE FUNCTION public.evaluate_grammar_shadow_v2_expectations(p_expectations jsonb, p_shadow_projection jsonb, p_comparison jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
DECLARE
  v_expectations jsonb :=
    coalesce(p_expectations,'{}'::jsonb);

  v_checks jsonb := '[]'::jsonb;

  v_applicable integer := 0;
  v_passed integer := 0;
  v_failed integer := 0;
  v_skipped integer := 0;

  v_expected jsonb;
  v_actual jsonb;
  v_ok boolean;

  v_item jsonb;
  v_items jsonb;

  v_expected_token text;
  v_expected_pos text;
  v_actual_pos text;
BEGIN
  -- ------------------------------------------------------------------------
  -- Schema
  -- ------------------------------------------------------------------------
  IF v_expectations ? 'expected_shadow_schema' THEN
    v_applicable := v_applicable + 1;

    v_expected :=
      v_expectations->'expected_shadow_schema';

    v_actual :=
      coalesce(
        p_shadow_projection->'schemas',
        '[]'::jsonb
      );

    v_ok :=
      public.grammar_shadow_v2_jsonb_has_all(
        v_actual,
        v_expected
      );

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','expected_shadow_schema',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',v_expected,
             'actual',v_actual
           )
         );
  END IF;


  -- ------------------------------------------------------------------------
  -- Diagnostics
  -- ------------------------------------------------------------------------
  IF v_expectations ? 'expected_shadow_diagnostic' THEN
    v_applicable := v_applicable + 1;

    v_expected :=
      v_expectations->'expected_shadow_diagnostic';

    v_actual :=
      coalesce(
        p_shadow_projection->'diagnostic_codes',
        '[]'::jsonb
      );

    v_ok :=
      public.grammar_shadow_v2_jsonb_has_all(
        v_actual,
        v_expected
      );

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','expected_shadow_diagnostic',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',v_expected,
             'actual',v_actual
           )
         );
  END IF;


  -- ------------------------------------------------------------------------
  -- Morph resolution
  --
  -- Current corpus uses this only for one-token ambiguity cases.
  -- We intentionally match "any token has expected status" to remain
  -- compatible with future multi-token cases unless a token-specific
  -- expectation schema is introduced.
  -- ------------------------------------------------------------------------
  IF v_expectations ? 'expected_shadow_resolution' THEN
    v_applicable := v_applicable + 1;

    v_expected :=
      v_expectations->'expected_shadow_resolution';

    SELECT coalesce(
      jsonb_agg(
        m->>'resolution_status'
        ORDER BY
          coalesce(
            (m->>'token_index')::integer,
            0
          )
      ),
      '[]'::jsonb
    )
    INTO v_actual
    FROM jsonb_array_elements(
      coalesce(
        p_shadow_projection->'morph_resolutions',
        '[]'::jsonb
      )
    ) m;

    v_ok :=
      public.grammar_shadow_v2_jsonb_has_all(
        v_actual,
        v_expected
      );

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','expected_shadow_resolution',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',v_expected,
             'actual',v_actual
           )
         );
  END IF;


  -- ------------------------------------------------------------------------
  -- Expected token POS
  -- ------------------------------------------------------------------------
  IF v_expectations ? 'expected_shadow_pos' THEN
    v_items :=
      CASE
        WHEN jsonb_typeof(
               v_expectations->'expected_shadow_pos'
             )='array'
        THEN v_expectations->'expected_shadow_pos'
        ELSE jsonb_build_array(
               v_expectations->'expected_shadow_pos'
             )
      END;

    FOR v_item IN
      SELECT value
      FROM jsonb_array_elements(v_items)
    LOOP
      v_applicable := v_applicable + 1;

      v_expected_token :=
        public.normalize_surface_form(
          v_item->>'token'
        );

      v_expected_pos :=
        public.grammar_shadow_v2_normalize_pos(
          v_item->>'pos'
        );

      SELECT
        public.grammar_shadow_v2_normalize_pos(
          t->>'selected_pos'
        )
      INTO v_actual_pos
      FROM jsonb_array_elements(
        coalesce(
          p_shadow_projection->'tokens',
          '[]'::jsonb
        )
      ) t
      WHERE coalesce(
              t->>'normalized_surface',
              public.normalize_surface_form(
                t->>'surface'
              )
            )
            =
            v_expected_token
      ORDER BY (t->>'ordinal')::integer
      LIMIT 1;

      v_ok :=
        v_expected_token IS NOT NULL
        AND v_expected_pos IS NOT NULL
        AND v_actual_pos=v_expected_pos;

      IF v_ok THEN
        v_passed := v_passed + 1;
      ELSE
        v_failed := v_failed + 1;
      END IF;

      v_checks :=
        v_checks
        || jsonb_build_array(
             jsonb_build_object(
               'key','expected_shadow_pos',
               'status',
                 CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
               'token',v_expected_token,
               'expected',v_expected_pos,
               'actual',v_actual_pos
             )
           );
    END LOOP;
  END IF;


  -- ------------------------------------------------------------------------
  -- Phrase type
  -- ------------------------------------------------------------------------
  IF v_expectations ? 'expected_shadow_phrase_type' THEN
    v_applicable := v_applicable + 1;

    v_expected :=
      v_expectations->'expected_shadow_phrase_type';

    v_actual :=
      coalesce(
        p_comparison
        #>
        '{structure_metrics,shadow_phrase_types}',
        '[]'::jsonb
      );

    v_ok :=
      public.grammar_shadow_v2_jsonb_has_all(
        v_actual,
        v_expected
      );

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','expected_shadow_phrase_type',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',v_expected,
             'actual',v_actual
           )
         );
  END IF;


  -- ------------------------------------------------------------------------
  -- Phrase role
  -- ------------------------------------------------------------------------
  IF v_expectations ? 'expected_shadow_phrase_role' THEN
    v_applicable := v_applicable + 1;

    v_expected :=
      v_expectations->'expected_shadow_phrase_role';

    v_actual :=
      coalesce(
        p_comparison
        #>
        '{structure_metrics,shadow_phrase_roles}',
        '[]'::jsonb
      );

    v_ok :=
      public.grammar_shadow_v2_jsonb_has_all(
        v_actual,
        v_expected
      );

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','expected_shadow_phrase_role',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',v_expected,
             'actual',v_actual
           )
         );
  END IF;


  -- ------------------------------------------------------------------------
  -- Dependency relation
  -- ------------------------------------------------------------------------
  IF v_expectations ? 'expected_shadow_dependency_relation' THEN
    v_applicable := v_applicable + 1;

    v_expected :=
      v_expectations
      ->'expected_shadow_dependency_relation';

    v_actual :=
      coalesce(
        p_comparison
        #>
        '{structure_metrics,shadow_dependency_relations}',
        '[]'::jsonb
      );

    v_ok :=
      public.grammar_shadow_v2_jsonb_has_all(
        v_actual,
        v_expected
      );

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key',
               'expected_shadow_dependency_relation',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',v_expected,
             'actual',v_actual
           )
         );
  END IF;


  -- ------------------------------------------------------------------------
  -- Count expectations
  -- ------------------------------------------------------------------------
  IF v_expectations ? 'expected_shadow_clause_count' THEN
    v_applicable := v_applicable + 1;

    v_ok :=
      coalesce(
        (
          p_shadow_projection
          ->>
          'clause_count'
        )::integer,
        0
      )
      =
      (
        v_expectations
        ->>
        'expected_shadow_clause_count'
      )::integer;

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','expected_shadow_clause_count',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',
               (
                 v_expectations
                 ->>
                 'expected_shadow_clause_count'
               )::integer,
             'actual',
               coalesce(
                 (
                   p_shadow_projection
                   ->>
                   'clause_count'
                 )::integer,
                 0
               )
           )
         );
  END IF;


  IF v_expectations ? 'expected_shadow_subject_count' THEN
    v_applicable := v_applicable + 1;

    v_ok :=
      coalesce(
        (
          p_shadow_projection
          ->>
          'subject_count'
        )::integer,
        0
      )
      =
      (
        v_expectations
        ->>
        'expected_shadow_subject_count'
      )::integer;

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','expected_shadow_subject_count',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',
               (
                 v_expectations
                 ->>
                 'expected_shadow_subject_count'
               )::integer,
             'actual',
               coalesce(
                 (
                   p_shadow_projection
                   ->>
                   'subject_count'
                 )::integer,
                 0
               )
           )
         );
  END IF;


  IF v_expectations ? 'expected_shadow_predicate_count' THEN
    v_applicable := v_applicable + 1;

    v_ok :=
      coalesce(
        (
          p_shadow_projection
          ->>
          'predicate_count'
        )::integer,
        0
      )
      =
      (
        v_expectations
        ->>
        'expected_shadow_predicate_count'
      )::integer;

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','expected_shadow_predicate_count',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',
               (
                 v_expectations
                 ->>
                 'expected_shadow_predicate_count'
               )::integer,
             'actual',
               coalesce(
                 (
                   p_shadow_projection
                   ->>
                   'predicate_count'
                 )::integer,
                 0
               )
           )
         );
  END IF;


  IF v_expectations ? 'expected_shadow_phrase_count' THEN
    v_applicable := v_applicable + 1;

    v_ok :=
      coalesce(
        (
          p_shadow_projection
          ->>
          'phrase_count'
        )::integer,
        0
      )
      =
      (
        v_expectations
        ->>
        'expected_shadow_phrase_count'
      )::integer;

    IF v_ok THEN
      v_passed := v_passed + 1;
    ELSE
      v_failed := v_failed + 1;
    END IF;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','expected_shadow_phrase_count',
             'status',
               CASE WHEN v_ok THEN 'passed' ELSE 'failed' END,
             'expected',
               (
                 v_expectations
                 ->>
                 'expected_shadow_phrase_count'
               )::integer,
             'actual',
               coalesce(
                 (
                   p_shadow_projection
                   ->>
                   'phrase_count'
                 )::integer,
                 0
               )
           )
         );
  END IF;


  -- ------------------------------------------------------------------------
  -- Informational old-schema keys
  -- ------------------------------------------------------------------------
  IF v_expectations ? 'structural_signal' THEN
    v_skipped := v_skipped + 1;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','structural_signal',
             'status','informational',
             'value',
               v_expectations->'structural_signal'
           )
         );
  END IF;


  IF v_expectations ? 'known_structural_limit' THEN
    v_skipped := v_skipped + 1;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','known_structural_limit',
             'status','informational',
             'value',
               v_expectations->'known_structural_limit'
           )
         );
  END IF;


  IF v_expectations ? 'legacy_behavior' THEN
    v_skipped := v_skipped + 1;

    v_checks :=
      v_checks
      || jsonb_build_array(
           jsonb_build_object(
             'key','legacy_behavior',
             'status','informational',
             'value',
               v_expectations->'legacy_behavior'
           )
         );
  END IF;


  RETURN jsonb_build_object(
    'expectation_version',
      'grammar-shadow-expectations-v2.2',

    'machine_check_count',
      v_applicable,

    'passed_count',
      v_passed,

    'failed_count',
      v_failed,

    'informational_count',
      v_skipped,

    'passed',
      (v_failed=0),

    'checks',
      v_checks
  );
END;
$function$
