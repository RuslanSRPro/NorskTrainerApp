-- live definition (pg_get_functiondef), overloads: 1

-- args: p_rule_id uuid, p_fixture jsonb
CREATE OR REPLACE FUNCTION public.evaluate_grammar_runtime_rule_v0_1(p_rule_id uuid, p_fixture jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_rule public.grammar_rules%ROWTYPE;

  v_actual_matches jsonb := '[]'::jsonb;
  v_actual_tokens jsonb := '[]'::jsonb;
  v_actual_dependencies jsonb := '[]'::jsonb;
  v_actual_diagnostics jsonb := '[]'::jsonb;
  v_trace jsonb := '[]'::jsonb;

  -- candidate_constraint
  v_trigger_class text;
  v_surface text;
  v_candidate jsonb;
  v_candidate_id text;
  v_add_delta integer := 0;
  v_nrg_word_class text;
  v_has_protect boolean := false;

  -- feature_unification
  v_adj jsonb;
  v_controller jsonb;
  v_relation_exists boolean := false;
  v_applicable boolean := false;
  v_satisfied boolean;
  v_feature text;
  v_add_score integer := 0;
  v_sub_score integer := 0;
  v_dependency_relation text;
  v_diag_code text;
  v_diag_severity text;

  -- relative_order
  v_clause jsonb;
  v_schema text;
  v_branch text;
  v_first_ref text;
  v_second_ref text;
  v_first_pos integer;
  v_second_pos integer;
  v_interpretation_value text;
BEGIN
  SELECT *
  INTO v_rule
  FROM public.grammar_rules
  WHERE id=p_rule_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Runtime rule % was not found',p_rule_id;
  END IF;

  IF v_rule.runtime_manifest_id IS NULL THEN
    RAISE EXCEPTION
      'Runtime Evaluator V0.1 accepts only manifest-compiled rules';
  END IF;

  IF v_rule.pattern_type NOT IN (
    'candidate_constraint',
    'feature_unification',
    'relative_order'
  ) THEN
    RAISE EXCEPTION
      'Runtime Evaluator V0.1 does not support pattern_type=%',
      v_rule.pattern_type;
  END IF;

  IF NOT public.validate_grammar_rule_pattern(
    v_rule.pattern_type,v_rule.pattern
  ) THEN
    RAISE EXCEPTION 'Rule % has invalid compiled pattern',v_rule.code;
  END IF;


  -- ========================================================================
  -- A. candidate_constraint
  -- ========================================================================
  IF v_rule.pattern_type='candidate_constraint' THEN

    SELECT t.trigger_key
    INTO v_trigger_class
    FROM public.grammar_rule_triggers t
    WHERE t.rule_id=v_rule.id
      AND t.is_active
      AND t.trigger_type='lexical_class'
    ORDER BY t.priority DESC,t.id
    LIMIT 1;

    IF v_trigger_class IS NULL THEN
      RAISE EXCEPTION
        'candidate_constraint rule % has no active lexical_class trigger',
        v_rule.code;
    END IF;

    SELECT
      tok->>'surface',
      cand
    INTO
      v_surface,
      v_candidate
    FROM jsonb_array_elements(
      coalesce(p_fixture->'tokens','[]'::jsonb)
    ) tok
    CROSS JOIN LATERAL jsonb_array_elements(
      coalesce(tok->'candidates','[]'::jsonb)
    ) cand
    WHERE cand->>'pos'='preposition'
      AND coalesce(
            cand#>'{lexeme,classes}',
            '[]'::jsonb
          ) ? v_trigger_class
    LIMIT 1;

    v_candidate_id := v_candidate->>'id';

    SELECT coalesce((a->>'delta')::integer,0)
    INTO v_add_delta
    FROM jsonb_array_elements(v_rule.actions) a
    WHERE a->>'action'='add_candidate_score'
    LIMIT 1;

    SELECT
      coalesce(a#>>'{value,nrg_word_class}','preposition')
    INTO v_nrg_word_class
    FROM jsonb_array_elements(v_rule.actions) a
    WHERE a->>'action'='add_interpretation'
    LIMIT 1;

    SELECT EXISTS (
      SELECT 1
      FROM jsonb_array_elements(v_rule.actions) a
      WHERE a->>'action'='protect_candidate'
    )
    INTO v_has_protect;

    v_applicable := v_candidate_id IS NOT NULL;

    IF v_applicable THEN
      v_actual_matches := jsonb_build_array(
        jsonb_build_object(
          'rule_code',v_rule.code,
          'applicable',true,
          'actions',
            jsonb_build_array(
              jsonb_build_object(
                'action','add_candidate_score',
                'target',v_candidate_id,
                'delta',v_add_delta
              ),
              jsonb_build_object(
                'action','protect_candidate',
                'target',v_candidate_id
              ),
              jsonb_build_object(
                'action','add_interpretation',
                'target',v_candidate_id,
                'nrg_word_class',coalesce(v_nrg_word_class,'preposition')
              )
            ),
          'diagnostics','[]'::jsonb
        )
      );

      v_actual_tokens := jsonb_build_array(
        jsonb_build_object(
          'surface',v_surface,
          'candidate_id',v_candidate_id,
          'nrg_pos',coalesce(v_nrg_word_class,'preposition'),
          'grammar_score_delta',v_add_delta,
          'protected',v_has_protect
        )
      );

      v_trace := jsonb_build_array(
        jsonb_build_object(
          'rule_code',v_rule.code,
          'reason','lexical_class_candidate_constraint',
          'lexical_class',v_trigger_class,
          'candidate_id',v_candidate_id,
          'score_delta',v_add_delta
        )
      );
    ELSE
      v_actual_matches := jsonb_build_array(
        jsonb_build_object(
          'rule_code',v_rule.code,
          'applicable',false,
          'actions','[]'::jsonb,
          'diagnostics','[]'::jsonb
        )
      );
    END IF;


  -- ========================================================================
  -- B. feature_unification
  -- ========================================================================
  ELSIF v_rule.pattern_type='feature_unification' THEN

    SELECT n
    INTO v_adj
    FROM jsonb_array_elements(
      coalesce(p_fixture->'graph_nodes','[]'::jsonb)
    ) n
    WHERE n->>'id'='adj'
    LIMIT 1;

    SELECT n
    INTO v_controller
    FROM jsonb_array_elements(
      coalesce(p_fixture->'graph_nodes','[]'::jsonb)
    ) n
    WHERE n->>'id'='controller'
    LIMIT 1;

    SELECT EXISTS (
      SELECT 1
      FROM jsonb_array_elements(
        coalesce(p_fixture->'relations','[]'::jsonb)
      ) rel
      WHERE rel->>'type'='agreement_controller'
        AND rel->>'source'='adj'
        AND rel->>'target'='controller'
    )
    INTO v_relation_exists;

    v_applicable :=
      v_adj IS NOT NULL
      AND v_controller IS NOT NULL
      AND v_relation_exists;

    IF v_applicable THEN
      v_satisfied := true;

      FOR v_feature IN
        SELECT jsonb_array_elements_text(
          coalesce(v_rule.pattern->'features','[]'::jsonb)
        )
      LOOP
        -- Only features exposed by the controller participate.
        IF v_controller->'features' ? v_feature THEN
          IF NOT (v_adj->'features' ? v_feature)
             OR (
               v_adj#>>ARRAY['features',v_feature]
               IS DISTINCT FROM
               v_controller#>>ARRAY['features',v_feature]
             )
          THEN
            v_satisfied := false;
            EXIT;
          END IF;
        END IF;
      END LOOP;
    ELSE
      v_satisfied := NULL;
    END IF;

    SELECT coalesce((a->>'delta')::integer,0)
    INTO v_add_score
    FROM jsonb_array_elements(v_rule.actions) a
    WHERE a->>'action'='add_candidate_score'
    LIMIT 1;

    SELECT coalesce((a->>'delta')::integer,0)
    INTO v_sub_score
    FROM jsonb_array_elements(v_rule.actions) a
    WHERE a->>'action'='subtract_candidate_score'
    LIMIT 1;

    SELECT a->>'relation'
    INTO v_dependency_relation
    FROM jsonb_array_elements(v_rule.actions) a
    WHERE a->>'action'='create_dependency'
    LIMIT 1;

    SELECT
      a#>>'{value,code}',
      a->>'severity'
    INTO
      v_diag_code,
      v_diag_severity
    FROM jsonb_array_elements(v_rule.actions) a
    WHERE a->>'action'='emit_diagnostic'
    LIMIT 1;

    IF NOT v_applicable THEN
      v_actual_matches := jsonb_build_array(
        jsonb_build_object(
          'rule_code',v_rule.code,
          'applicable',false,
          'satisfied',NULL,
          'actions','[]'::jsonb,
          'diagnostics','[]'::jsonb
        )
      );

    ELSIF v_satisfied THEN
      v_actual_dependencies := jsonb_build_array(
        jsonb_build_object(
          'source','adj',
          'target','controller',
          'relation',coalesce(v_dependency_relation,'agreement_with')
        )
      );

      v_actual_matches := jsonb_build_array(
        jsonb_build_object(
          'rule_code',v_rule.code,
          'applicable',true,
          'satisfied',true,
          'actions',
            jsonb_build_array(
              jsonb_build_object(
                'action','add_candidate_score',
                'target','adj',
                'delta',v_add_score
              ),
              jsonb_build_object(
                'action','create_dependency',
                'source','adj',
                'target','controller',
                'relation',coalesce(v_dependency_relation,'agreement_with')
              )
            ),
          'diagnostics','[]'::jsonb
        )
      );

    ELSE
      v_actual_dependencies := jsonb_build_array(
        jsonb_build_object(
          'source','adj',
          'target','controller',
          'relation',coalesce(v_dependency_relation,'agreement_with')
        )
      );

      v_actual_diagnostics := jsonb_build_array(
        jsonb_build_object(
          'code',coalesce(v_diag_code,'adjective_agreement_mismatch'),
          'severity',coalesce(v_diag_severity,'suggestion')
        )
      );

      v_actual_matches := jsonb_build_array(
        jsonb_build_object(
          'rule_code',v_rule.code,
          'applicable',true,
          'satisfied',false,
          'actions',
            jsonb_build_array(
              jsonb_build_object(
                'action','subtract_candidate_score',
                'target','adj',
                'delta',v_sub_score
              ),
              jsonb_build_object(
                'action','create_dependency',
                'source','adj',
                'target','controller',
                'relation',coalesce(v_dependency_relation,'agreement_with')
              )
            ),
          'diagnostics',v_actual_diagnostics
        )
      );
    END IF;

    v_trace := jsonb_build_array(
      jsonb_build_object(
        'rule_code',v_rule.code,
        'reason','feature_unification',
        'applicable',v_applicable,
        'satisfied',v_satisfied,
        'features',v_rule.pattern->'features'
      )
    );


  -- ========================================================================
  -- C. relative_order
  -- ========================================================================
  ELSIF v_rule.pattern_type='relative_order' THEN

    SELECT c
    INTO v_clause
    FROM jsonb_array_elements(
      coalesce(p_fixture->'clauses','[]'::jsonb)
    ) c
    LIMIT 1;

    v_schema := v_clause->>'schema';
    v_branch := v_rule.pattern->>'branch_id';
    v_first_ref := v_rule.pattern#>>'{required_order,0}';
    v_second_ref := v_rule.pattern#>>'{required_order,1}';

    SELECT (m->>'position')::integer
    INTO v_first_pos
    FROM jsonb_array_elements(
      coalesce(v_clause->'members','[]'::jsonb)
    ) m
    WHERE m->>'id'=v_first_ref
    LIMIT 1;

    SELECT (m->>'position')::integer
    INTO v_second_pos
    FROM jsonb_array_elements(
      coalesce(v_clause->'members','[]'::jsonb)
    ) m
    WHERE m->>'id'=v_second_ref
    LIMIT 1;

    v_applicable :=
      v_clause IS NOT NULL
      AND v_schema=v_branch
      AND v_first_pos IS NOT NULL
      AND v_second_pos IS NOT NULL;

    IF v_applicable THEN
      v_satisfied := v_first_pos < v_second_pos;
    ELSE
      v_satisfied := NULL;
    END IF;

    SELECT a#>>'{value,word_order_rule}'
    INTO v_interpretation_value
    FROM jsonb_array_elements(v_rule.actions) a
    WHERE a->>'action'='add_interpretation'
    LIMIT 1;

    SELECT
      a#>>'{value,code}',
      a->>'severity'
    INTO
      v_diag_code,
      v_diag_severity
    FROM jsonb_array_elements(v_rule.actions) a
    WHERE a->>'action'='emit_diagnostic'
    LIMIT 1;

    IF NOT v_applicable THEN
      v_actual_matches := jsonb_build_array(
        jsonb_build_object(
          'rule_code',v_rule.code,
          'applicable',false,
          'satisfied',NULL,
          'actions','[]'::jsonb,
          'diagnostics','[]'::jsonb
        )
      );

    ELSIF v_satisfied THEN
      v_actual_matches := jsonb_build_array(
        jsonb_build_object(
          'rule_code',v_rule.code,
          'applicable',true,
          'satisfied',true,
          'actions',
            jsonb_build_array(
              jsonb_build_object(
                'action','add_interpretation',
                'word_order_rule',
                coalesce(
                  v_interpretation_value,
                  'schema_A_v-a_or_schema_B_a-v'
                )
              )
            ),
          'diagnostics','[]'::jsonb
        )
      );

    ELSE
      v_actual_diagnostics := jsonb_build_array(
        jsonb_build_object(
          'code',v_diag_code,
          'severity',coalesce(v_diag_severity,'warning')
        )
      );

      v_actual_matches := jsonb_build_array(
        jsonb_build_object(
          'rule_code',v_rule.code,
          'applicable',true,
          'satisfied',false,
          'actions',
            jsonb_build_array(
              jsonb_build_object(
                'action','emit_diagnostic',
                'code',v_diag_code,
                'severity',coalesce(v_diag_severity,'warning')
              )
            ),
          'diagnostics',v_actual_diagnostics
        )
      );
    END IF;

    v_trace := jsonb_build_array(
      jsonb_build_object(
        'rule_code',v_rule.code,
        'reason','relative_order',
        'branch',v_branch,
        'first_ref',v_first_ref,
        'second_ref',v_second_ref,
        'first_position',v_first_pos,
        'second_position',v_second_pos,
        'applicable',v_applicable,
        'satisfied',v_satisfied
      )
    );
  END IF;


  RETURN jsonb_build_object(
    'evaluator_version','grammar-runtime-evaluator-v0.1',
    'rule_code',v_rule.code,
    'pattern_type',v_rule.pattern_type,
    'rule_matches',v_actual_matches,
    'tokens',v_actual_tokens,
    'dependencies',v_actual_dependencies,
    'diagnostics',v_actual_diagnostics,
    'trace',v_trace
  );
END;
$function$
