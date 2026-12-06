-- live definition (pg_get_functiondef), overloads: 1

-- args: p_result jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_structural_dependency_bridge_v1(p_result jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_release_id uuid;
  v_rule_id uuid;
  v_rule_code text :=
    'nrg_rt_v1.structural.dependency.subject_of_predicate';

  v_result jsonb :=
    coalesce(p_result,'{}'::jsonb);

  v_graph jsonb :=
    coalesce(
      p_result->'language_graph',
      '{}'::jsonb
    );

  v_dependencies jsonb :=
    coalesce(
      p_result#>'{language_graph,dependencies}',
      '[]'::jsonb
    );

  v_phrases jsonb :=
    coalesce(
      p_result#>'{language_graph,phrases}',
      '[]'::jsonb
    );

  v_clauses jsonb :=
    coalesce(
      p_result#>'{language_graph,clauses}',
      '[]'::jsonb
    );

  v_rule_matches jsonb :=
    coalesce(
      p_result->'rule_matches',
      '[]'::jsonb
    );

  v_clause jsonb;
  v_predicate jsonb;

  v_clause_id text;
  v_subject_idx integer;
  v_subject_surface text;
  v_predicate_id text;
  v_predicate_idx integer;
  v_predicate_surface text;

  v_dependency jsonb;
BEGIN
  SELECT id
  INTO v_release_id
  FROM public.grammar_runtime_releases
  WHERE code=p_release_code;

  IF v_release_id IS NULL THEN
    RETURN v_result;
  END IF;

  -- Bridge exists only through child release membership.
  SELECT r.id
  INTO v_rule_id
  FROM public.grammar_runtime_release_rules rr
  JOIN public.grammar_rules r
    ON r.id=rr.rule_id
  WHERE rr.release_id=v_release_id
    AND rr.is_enabled
    AND r.code=v_rule_code
    AND r.pattern_type='dependency_pattern'
  LIMIT 1;

  IF v_rule_id IS NULL THEN
    RETURN v_result;
  END IF;

  FOR v_clause IN
    SELECT value
    FROM jsonb_array_elements(v_clauses)
  LOOP
    v_clause_id :=
      v_clause->>'id';

    v_subject_idx :=
      NULLIF(
        v_clause->>'subject_token_index',
        ''
      )::integer;

    v_subject_surface :=
      v_clause->>'subject_surface';

    v_predicate_id :=
      v_clause->>'predicate_phrase_id';

    IF v_subject_idx IS NULL
       OR v_predicate_id IS NULL
    THEN
      CONTINUE;
    END IF;

    SELECT p
    INTO v_predicate
    FROM jsonb_array_elements(v_phrases) p
    WHERE p->>'id'=v_predicate_id
      AND p->>'role'='predicate'
    LIMIT 1;

    IF v_predicate IS NULL THEN
      CONTINUE;
    END IF;

    v_predicate_idx :=
      NULLIF(
        v_predicate->>'head_token_index',
        ''
      )::integer;

    v_predicate_surface :=
      v_predicate->>'head_surface';

    -- Idempotent graph materialization.
    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(v_dependencies) d
      WHERE d->>'relation'='subject_of'
        AND coalesce(d->>'clause_id','')=
            coalesce(v_clause_id,'')
        AND NULLIF(
              d->>'source_token_index',
              ''
            )::integer
            =
            v_subject_idx
        AND coalesce(
              d->>'target_phrase_id',
              ''
            )
            =
            v_predicate_id
    ) THEN
      CONTINUE;
    END IF;

    v_dependency :=
      jsonb_strip_nulls(
        jsonb_build_object(
          'id',
            'dependency:subject_of:'
            || coalesce(v_clause_id,'clause')
            || ':token:'
            || v_subject_idx::text
            || ':phrase:'
            || v_predicate_id,

          'relation',
            'subject_of',

          'source_entity',
            'token',

          'source_token_index',
            v_subject_idx,

          'source_surface',
            v_subject_surface,

          'target_entity',
            'phrase',

          'target_phrase_id',
            v_predicate_id,

          'target_token_index',
            v_predicate_idx,

          'target_surface',
            v_predicate_surface,

          'clause_id',
            v_clause_id,

          'rule_id',
            v_rule_id,

          'rule_code',
            v_rule_code,

          'reason_code',
            'nrg_subject_of_finite_predicate',

          'bridge_version',
            'structural-dependency-bridge-v1'
        )
      );

    v_dependencies :=
      v_dependencies
      ||
      jsonb_build_array(
        v_dependency
      );

    v_rule_matches :=
      v_rule_matches
      ||
      jsonb_build_array(
        jsonb_build_object(
          'phase',
            'dependency_build',

          'operation',
            'create_dependency',

          'relation',
            'subject_of',

          'rule_id',
            v_rule_id,

          'rule_code',
            v_rule_code,

          'clause_id',
            v_clause_id,

          'source_token_index',
            v_subject_idx,

          'target_phrase_id',
            v_predicate_id,

          'reason_code',
            'nrg_subject_of_finite_predicate'
        )
      );
  END LOOP;

  v_graph :=
    jsonb_set(
      v_graph,
      '{dependencies}',
      v_dependencies,
      true
    );

  v_result :=
    jsonb_set(
      v_result,
      '{language_graph}',
      v_graph,
      true
    );

  v_result :=
    jsonb_set(
      v_result,
      '{rule_matches}',
      v_rule_matches,
      true
    );

  v_result :=
    jsonb_set(
      v_result,
      '{engine_version}',
      to_jsonb(
        'grammar-structural-shadow-v1.1'::text
      ),
      true
    );

  v_result :=
    v_result
    ||
    jsonb_build_object(
      'dependency_bridge_version',
        'structural-dependency-bridge-v1'
    );

  RETURN v_result;
END;
$function$
