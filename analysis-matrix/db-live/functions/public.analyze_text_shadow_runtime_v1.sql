-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_shadow_runtime_v1(p_text text, p_release_code text DEFAULT 'runtime-proof-v0'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_release public.grammar_runtime_releases%ROWTYPE;
  v_token record;
  v_token_json jsonb;

  v_tokens jsonb := '[]'::jsonb;
  v_rule_matches jsonb := '[]'::jsonb;
  v_language_tokens jsonb := '[]'::jsonb;
  v_execution_plan jsonb := '[]'::jsonb;
  v_warnings jsonb := '[]'::jsonb;

  v_rule record;
  v_status text;
  v_deferred integer := 0;
BEGIN
  SELECT *
  INTO v_release
  FROM public.grammar_runtime_releases
  WHERE code=p_release_code;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Runtime release % not found',p_release_code;
  END IF;

  IF v_release.status NOT IN ('golden','shadow','canary','active') THEN
    RAISE EXCEPTION
      'Shadow analyzer requires release at least golden; got %',
      v_release.status;
  END IF;


  -- Token window from the current simple tokenizer.
  FOR v_token IN
    WITH t AS (
      SELECT *
      FROM public.tokenize_text_simple(p_text)
      WHERE normalized_token<>''
    ),
    w AS (
      SELECT
        token_index,
        token,
        normalized_token,
        lag(normalized_token) OVER (ORDER BY token_index) AS prev_token,
        lead(normalized_token) OVER (ORDER BY token_index) AS next_token
      FROM t
    )
    SELECT *
    FROM w
    ORDER BY token_index
  LOOP
    v_token_json :=
      public.build_shadow_token_v1(
        v_token.token_index,
        v_token.token,
        v_token.normalized_token,
        v_token.prev_token,
        v_token.next_token,
        v_release.id
      );

    v_tokens := v_tokens || jsonb_build_array(v_token_json);

    v_rule_matches :=
      v_rule_matches ||
      coalesce(v_token_json->'rule_matches','[]'::jsonb);

    v_language_tokens :=
      v_language_tokens ||
      jsonb_build_array(
        jsonb_build_object(
          'id','tok:' || v_token.token_index,
          'token_index',v_token.token_index,
          'surface',v_token.token,
          'normalized',v_token.normalized_token,

          'source_candidate_count',
            coalesce(
              (v_token_json#>>'{surface_resolution,candidate_count}')::integer,
              0
            ),

          'source_pos',
            v_token_json#>>'{surface_resolution,selected_source_pos}',

          'nrg_pos',
            v_token_json#>>'{nrg_resolution,selected_nrg_pos}',

          'nrg_resolution_status',
            v_token_json#>>'{nrg_resolution,resolution_status}'
        )
      );
  END LOOP;


  -- Runtime execution plan.
  -- Only the lexical candidate_constraint family is executable from raw text
  -- in Shadow V1. Structural proof rules are explicitly deferred.
  FOR v_rule IN
    SELECT
      r.code,
      r.pattern_type,
      m.code AS manifest_code,
      m.execution_phase,
      m.dependencies
    FROM public.grammar_runtime_release_rules rr
    JOIN public.grammar_rules r ON r.id=rr.rule_id
    JOIN public.grammar_runtime_manifests m ON m.id=rr.manifest_id
    WHERE rr.release_id=v_release.id
      AND rr.is_enabled
    ORDER BY
      CASE m.execution_phase
        WHEN 'lexical_enrichment' THEN 1
        WHEN 'morphological_disambiguation' THEN 2
        WHEN 'local_pos_disambiguation' THEN 3
        WHEN 'phrase_build' THEN 4
        WHEN 'structural_pos_disambiguation' THEN 5
        WHEN 'construction_recognition' THEN 6
        WHEN 'construction_resolution' THEN 7
        WHEN 'predicate_build' THEN 8
        WHEN 'clause_build' THEN 9
        WHEN 'dependency_build' THEN 10
        WHEN 'grammar_validation' THEN 11
        WHEN 'interpretation' THEN 12
        ELSE 99
      END,
      r.code
  LOOP
    IF v_rule.pattern_type='candidate_constraint' THEN
      v_execution_plan :=
        v_execution_plan ||
        jsonb_build_array(
          jsonb_build_object(
            'rule_code',v_rule.code,
            'manifest_code',v_rule.manifest_code,
            'phase',v_rule.execution_phase,
            'pattern_type',v_rule.pattern_type,
            'status',
              CASE
                WHEN EXISTS (
                  SELECT 1
                  FROM jsonb_array_elements(v_rule_matches) rm
                  WHERE rm->>'rule_code'=v_rule.code
                )
                THEN 'executed_matched'
                ELSE 'executed_no_match'
              END
          )
        );
    ELSE
      v_deferred := v_deferred + 1;

      v_execution_plan :=
        v_execution_plan ||
        jsonb_build_array(
          jsonb_build_object(
            'rule_code',v_rule.code,
            'manifest_code',v_rule.manifest_code,
            'phase',v_rule.execution_phase,
            'pattern_type',v_rule.pattern_type,
            'status','deferred',
            'reason','upstream_structure_not_available_in_shadow_v1',
            'dependencies',v_rule.dependencies
          )
        );
    END IF;
  END LOOP;


  IF v_deferred>0 THEN
    v_warnings :=
      jsonb_build_array(
        jsonb_build_object(
          'code','shadow_v1_structural_rules_deferred',
          'severity','info',
          'deferred_rules',v_deferred,
          'message',
            'Shadow V1 intentionally executes lexical/POS rules only. '
            || 'Phrase/clause-dependent rules wait for the next structural wave.'
        )
      );
    v_status := 'partial_shadow';
  ELSE
    v_status := 'ready_shadow';
  END IF;


  RETURN jsonb_build_object(
    'mode','shadow',
    'status',v_status,
    'engine_version','grammar-shadow-runtime-v1',
    'runtime_release',jsonb_build_object(
      'id',v_release.id,
      'code',v_release.code,
      'status',v_release.status,
      'ir_version',v_release.ir_version,
      'compiler_version',v_release.compiler_version,
      'checksum',v_release.checksum
    ),
    'input_text',p_text,
    'pipeline',jsonb_build_object(
      'tokenizer','tokenize_text_simple',
      'tokenizer_version','legacy-simple-v1',
      'surface_resolver','resolve_surface_form_v2',
      'surface_resolver_version','surface-resolver-v2.0',
      'grammar_runtime','grammar-shadow-runtime-v1'
    ),
    'tokens',v_tokens,
    'rule_matches',v_rule_matches,
    'execution_plan',v_execution_plan,
    'language_graph',jsonb_build_object(
      'version','language-graph-shadow-v1',
      'tokens',v_language_tokens,
      'phrases','[]'::jsonb,
      'clauses','[]'::jsonb,
      'dependencies','[]'::jsonb
    ),
    'warnings',v_warnings
  );
END;
$function$
