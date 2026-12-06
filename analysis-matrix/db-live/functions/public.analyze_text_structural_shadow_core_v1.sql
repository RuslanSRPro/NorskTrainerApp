-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_core_v1(p_text text, p_release_code text DEFAULT 'runtime-structural-v1'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_release_id uuid;
  v_release_status text;

  -- Class dependencies obtained from the release, not word arrays.
  v_article_class text := 'indefinite_article';
  v_subject_class text := 'subject_pronoun';
  v_connector_class text := 'subjunction_connector';
  v_sentence_adv_class text := 'sentence_adverbial';

  v_np_head_pos text := 'noun';
  v_ap_head_pos text := 'adjective';

  v_tokens jsonb := '[]'::jsonb;
  v_token jsonb;
  v_prev jsonb;
  v_prev2 jsonb;

  v_phrases jsonb := '[]'::jsonb;
  v_dependencies jsonb := '[]'::jsonb;
  v_clauses jsonb := '[]'::jsonb;
  v_diagnostics jsonb := '[]'::jsonb;
  v_validation_results jsonb := '[]'::jsonb;
  v_rule_matches jsonb := '[]'::jsonb;

  v_selected_morph jsonb := '{}'::jsonb;
  v_morph_resolutions jsonb := '[]'::jsonb;

  v_row record;
  v_rule record;

  v_idx integer;
  v_start integer;
  v_head_surface text;

  v_article_token jsonb;
  v_article_features jsonb;

  v_adj_token jsonb;
  v_noun_token jsonb;

  v_noun_reading jsonb;
  v_adj_reading jsonb;
  v_candidate_reading jsonb;

  v_controller_features jsonb;
  v_noun_selected_id text;
  v_adj_selected_id text;

  v_agreement_rule_id uuid;
  v_schema_a_rule_id uuid;
  v_schema_b_rule_id uuid;

  v_agreement_actual jsonb;
  v_word_order_actual jsonb;

  v_connector_idx integer := NULL;
  v_subject_idx integer := NULL;
  v_finite_idx integer := NULL;
  v_adv_idx integer := NULL;

  v_finite_surface text;
  v_subject_surface text;
  v_connector_surface text;
  v_adv_surface text;

  v_finite_reading jsonb;

  v_vp_id text;
  v_schema text;

  v_sentence_count integer;
BEGIN
  SELECT id,status
  INTO v_release_id,v_release_status
  FROM public.grammar_runtime_releases
  WHERE code=p_release_code;

  IF v_release_id IS NULL THEN
    RAISE EXCEPTION
      'Runtime release % not found',
      p_release_code;
  END IF;

  IF v_release_status NOT IN (
    'build','golden','shadow','canary','active'
  ) THEN
    RAISE EXCEPTION
      'Structural evaluator cannot use release status %',
      v_release_status;
  END IF;

  -- Require exactly one simple sentence in Structural Golden V1.
  SELECT count(*)
  INTO v_sentence_count
  FROM public.tokenize_text_simple(p_text)
  WHERE normalized_token<>'';

  IF v_sentence_count=0 THEN
    RETURN jsonb_build_object(
      'mode','structural_shadow',
      'status','empty',
      'input_text',p_text,
      'tokens','[]'::jsonb,
      'language_graph',
        jsonb_build_object(
          'tokens','[]'::jsonb,
          'phrases','[]'::jsonb,
          'dependencies','[]'::jsonb,
          'clauses','[]'::jsonb,
          'morph_resolutions','[]'::jsonb
        ),
      'diagnostics','[]'::jsonb
    );
  END IF;

  -- Resolve key dependency classes from structural manifests where possible.
  SELECT d.value
  INTO v_article_class
  FROM public.grammar_runtime_release_rules rr
  JOIN public.grammar_runtime_manifests m
    ON m.id=rr.manifest_id
  CROSS JOIN LATERAL jsonb_array_elements_text(
    coalesce(
      m.dependencies->'lexical_classes',
      '[]'::jsonb
    )
  ) d(value)
  JOIN public.grammar_rules r
    ON r.id=rr.rule_id
  WHERE rr.release_id=v_release_id
    AND rr.is_enabled
    AND r.pattern_type='phrase_pattern'
    AND r.pattern->>'build_strategy'=
      'head_plus_left_dependents'
  ORDER BY d.value
  LIMIT 1;

  SELECT d.value
  INTO v_subject_class
  FROM public.grammar_runtime_release_rules rr
  JOIN public.grammar_runtime_manifests m
    ON m.id=rr.manifest_id
  CROSS JOIN LATERAL jsonb_array_elements_text(
    coalesce(
      m.dependencies->'lexical_classes',
      '[]'::jsonb
    )
  ) d(value)
  JOIN public.grammar_rules r
    ON r.id=rr.rule_id
  WHERE rr.release_id=v_release_id
    AND rr.is_enabled
    AND r.pattern_type='clause_pattern'
    AND r.pattern->>'clause_operation'=
      'build_finite_clause'
  ORDER BY d.value
  LIMIT 1;

  SELECT t.trigger_key
  INTO v_connector_class
  FROM public.grammar_runtime_release_rules rr
  JOIN public.grammar_rules r
    ON r.id=rr.rule_id
  JOIN public.grammar_rule_triggers t
    ON t.rule_id=r.id
   AND t.is_active
   AND t.trigger_type='lexical_class'
  WHERE rr.release_id=v_release_id
    AND rr.is_enabled
    AND r.pattern_type='graph_pattern'
    AND r.pattern->>'graph_operation'='assign_field'
    AND r.pattern->>'field'='f'
  LIMIT 1;

  SELECT t.trigger_key
  INTO v_sentence_adv_class
  FROM public.grammar_runtime_release_rules rr
  JOIN public.grammar_rules r
    ON r.id=rr.rule_id
  JOIN public.grammar_rule_triggers t
    ON t.rule_id=r.id
   AND t.is_active
   AND t.trigger_type='lexical_class'
  WHERE rr.release_id=v_release_id
    AND rr.is_enabled
    AND r.pattern_type='graph_pattern'
    AND r.pattern->>'graph_operation'='assign_field'
    AND r.pattern->>'field'='midfield_adverbial'
  LIMIT 1;

  -- Build enriched tokens.
  FOR v_row IN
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
        lag(normalized_token)
          OVER (ORDER BY token_index)
          AS prev_token,

        lead(normalized_token)
          OVER (ORDER BY token_index)
          AS next_token
      FROM t
    )
    SELECT *
    FROM w
    ORDER BY token_index
  LOOP
    v_token :=
      public.build_structural_token_v1(
        v_row.token_index,
        v_row.token,
        v_row.normalized_token,
        v_row.prev_token,
        v_row.next_token,
        v_release_id
      );

    v_tokens :=
      v_tokens
      || jsonb_build_array(v_token);
  END LOOP;


  -- ========================================================================
  -- PHRASE BUILD: AP
  -- ========================================================================
  FOR v_row IN
    SELECT
      (t->>'token_index')::integer AS token_index,
      t
    FROM jsonb_array_elements(v_tokens) t
    WHERE public.structural_token_has_source_pos_v1(
      t,
      v_ap_head_pos
    )
    ORDER BY (t->>'token_index')::integer
  LOOP
    v_phrases :=
      v_phrases
      || jsonb_build_array(
           jsonb_build_object(
             'id',
               'ap:' || v_row.token_index,

             'type',
               'AP',

             'head_token_index',
               v_row.token_index,

             'head_surface',
               v_row.t->>'surface',

             'span_start',
               v_row.token_index,

             'span_end',
               v_row.token_index,

             'member_token_indices',
               jsonb_build_array(
                 v_row.token_index
               )
           )
         );

    v_rule_matches :=
      v_rule_matches
      || jsonb_build_array(
           jsonb_build_object(
             'phase','phrase_build',
             'operation','create_phrase',
             'phrase_type','AP',
             'head_token_index',
               v_row.token_index
           )
         );
  END LOOP;


  -- ========================================================================
  -- PHRASE BUILD: NP
  -- ========================================================================
  FOR v_row IN
    SELECT
      (t->>'token_index')::integer AS token_index,
      t
    FROM jsonb_array_elements(v_tokens) t
    WHERE public.structural_token_has_source_pos_v1(
      t,
      v_np_head_pos
    )
    ORDER BY (t->>'token_index')::integer
  LOOP
    v_idx := v_row.token_index;
    v_noun_token := v_row.t;
    v_start := v_idx;

    SELECT t
    INTO v_prev
    FROM jsonb_array_elements(v_tokens) t
    WHERE (t->>'token_index')::integer=v_idx-1
    LIMIT 1;

    SELECT t
    INTO v_prev2
    FROM jsonb_array_elements(v_tokens) t
    WHERE (t->>'token_index')::integer=v_idx-2
    LIMIT 1;

    -- noun <- adjective
    IF v_prev IS NOT NULL
       AND public.structural_token_has_source_pos_v1(
             v_prev,
             v_ap_head_pos
           )
    THEN
      v_start := v_idx-1;
      v_adj_token := v_prev;

      -- article + adjective + noun
      IF v_prev2 IS NOT NULL
         AND public.structural_token_has_class_v1(
               v_prev2,
               v_article_class
             )
      THEN
        v_start := v_idx-2;
        v_article_token := v_prev2;
      ELSE
        v_article_token := NULL;
      END IF;

    -- article + noun
    ELSIF v_prev IS NOT NULL
       AND public.structural_token_has_class_v1(
             v_prev,
             v_article_class
           )
    THEN
      v_start := v_idx-1;
      v_article_token := v_prev;
      v_adj_token := NULL;

    ELSE
      v_article_token := NULL;
      v_adj_token := NULL;
    END IF;

    v_phrases :=
      v_phrases
      || jsonb_build_array(
           jsonb_build_object(
             'id',
               'np:' || v_idx,

             'type',
               'NP',

             'head_token_index',
               v_idx,

             'head_surface',
               v_noun_token->>'surface',

             'span_start',
               v_start,

             'span_end',
               v_idx,

             'member_token_indices',
               (
                 SELECT jsonb_agg(x)
                 FROM generate_series(
                   v_start,
                   v_idx
                 ) x
               )
           )
         );

    -- --------------------------------------------------
    -- Attributive AP -> NP agreement_controller
    -- --------------------------------------------------
    IF v_adj_token IS NOT NULL THEN
      v_dependencies :=
        v_dependencies
        || jsonb_build_array(
             jsonb_build_object(
               'relation',
                 'agreement_controller',

               'source_token_index',
                 (v_adj_token->>'token_index')::integer,

               'source_surface',
                 v_adj_token->>'surface',

               'target_token_index',
                 v_idx,

               'target_surface',
                 v_noun_token->>'surface'
             )
           );

      -- Article features, when present, resolve the nominal controller
      -- before adjective agreement is evaluated.
      v_article_features := NULL;

      IF v_article_token IS NOT NULL THEN
        SELECT c#>'{evidence,grammatical_features}'
        INTO v_article_features
        FROM jsonb_array_elements(
          coalesce(
            v_article_token->'lexical_classes',
            '[]'::jsonb
          )
        ) c
        WHERE c->>'class_code'=v_article_class
        LIMIT 1;
      END IF;

      v_noun_reading := NULL;
      v_noun_selected_id := NULL;

      -- Prefer noun reading compatible with article features.
      IF v_article_features IS NOT NULL THEN
        SELECT r
        INTO v_noun_reading
        FROM jsonb_array_elements(
          coalesce(
            v_noun_token#>'{morphology,readings}',
            '[]'::jsonb
          )
        ) r
        WHERE r->>'source_pos'='noun'
          AND (
            r->'features'
            @>
            v_article_features
          )
        ORDER BY r->>'reading_id'
        LIMIT 1;
      END IF;

      -- Otherwise, a single noun reading is enough.
      IF v_noun_reading IS NULL THEN
        SELECT r
        INTO v_noun_reading
        FROM jsonb_array_elements(
          coalesce(
            v_noun_token#>'{morphology,readings}',
            '[]'::jsonb
          )
        ) r
        WHERE r->>'source_pos'='noun'
        ORDER BY r->>'reading_id'
        LIMIT 1;

        IF (
          SELECT count(*)
          FROM jsonb_array_elements(
            coalesce(
              v_noun_token#>'{morphology,readings}',
              '[]'::jsonb
            )
          ) r
          WHERE r->>'source_pos'='noun'
        ) <> 1
        AND v_article_features IS NULL
        THEN
          -- Keep ambiguity for later joint agreement search.
          v_noun_reading := NULL;
        END IF;
      END IF;

      -- If noun is still ambiguous, search noun+adjective pairs jointly.
      IF v_noun_reading IS NULL THEN
        SELECT nr,ar
        INTO v_noun_reading,v_adj_reading
        FROM jsonb_array_elements(
          coalesce(
            v_noun_token#>'{morphology,readings}',
            '[]'::jsonb
          )
        ) nr
        CROSS JOIN jsonb_array_elements(
          coalesce(
            v_adj_token#>'{morphology,readings}',
            '[]'::jsonb
          )
        ) ar
        WHERE nr->>'source_pos'='noun'
          AND ar->>'source_pos'='adjective'

          AND (
            nr#>>'{features,Number}' IS NULL
            OR ar#>>'{features,Number}' IS NULL
            OR nr#>>'{features,Number}'
               =
               ar#>>'{features,Number}'
          )

          AND (
            nr#>>'{features,Definite}' IS NULL
            OR ar#>>'{features,Definite}' IS NULL
            OR nr#>>'{features,Definite}'
               =
               ar#>>'{features,Definite}'
          )

          AND (
            nr#>>'{features,Number}'='Plur'
            OR nr#>>'{features,Gender}' IS NULL
            OR ar#>>'{features,Gender}' IS NULL
            OR nr#>>'{features,Gender}'
               =
               ar#>>'{features,Gender}'
          )
        ORDER BY
          nr->>'reading_id',
          ar->>'reading_id'
        LIMIT 1;
      ELSE
        v_adj_reading := NULL;
      END IF;

      IF v_noun_reading IS NOT NULL THEN
        v_noun_selected_id :=
          v_noun_reading->>'reading_id';

        v_selected_morph :=
          jsonb_set(
            v_selected_morph,
            ARRAY[v_idx::text],
            jsonb_build_object(
              'reading_id',
                v_noun_selected_id,

              'reason',
                CASE
                  WHEN v_article_features IS NOT NULL
                  THEN 'np_article_features'
                  ELSE 'agreement_controller'
                END
            ),
            true
          );
      END IF;

      -- Controller projection:
      -- plural agreement does not require gender.
      IF v_noun_reading IS NOT NULL THEN
        v_controller_features :=
          jsonb_strip_nulls(
            jsonb_build_object(
              'Gender',
                CASE
                  WHEN v_noun_reading#>>'{features,Number}'='Plur'
                  THEN NULL
                  ELSE v_noun_reading#>>'{features,Gender}'
                END,

              'AgreementGender',
                CASE
                  WHEN v_noun_reading#>>'{features,Number}'='Plur'
                  THEN NULL
                  ELSE v_noun_reading#>>'{features,AgreementGender}'
                END,

              'Number',
                v_noun_reading#>>'{features,Number}',

              'Definite',
                v_noun_reading#>>'{features,Definite}'
            )
          );
      ELSE
        v_controller_features := '{}'::jsonb;
      END IF;

      -- If joint search did not already choose adjective reading,
      -- find the reading compatible with the controller.
      IF v_adj_reading IS NULL
         AND v_noun_reading IS NOT NULL
      THEN
        SELECT r
        INTO v_adj_reading
        FROM jsonb_array_elements(
          coalesce(
            v_adj_token#>'{morphology,readings}',
            '[]'::jsonb
          )
        ) r
        WHERE r->>'source_pos'='adjective'

          AND (
            v_controller_features->>'Number' IS NULL
            OR r#>>'{features,Number}' IS NULL
            OR v_controller_features->>'Number'
               =
               r#>>'{features,Number}'
          )

          AND (
            v_controller_features->>'Definite' IS NULL
            OR r#>>'{features,Definite}' IS NULL
            OR v_controller_features->>'Definite'
               =
               r#>>'{features,Definite}'
          )

          AND (
            v_controller_features->>'Gender' IS NULL
            OR r#>>'{features,Gender}' IS NULL
            OR v_controller_features->>'Gender'
               =
               r#>>'{features,Gender}'
          )
        ORDER BY r->>'reading_id'
        LIMIT 1;
      END IF;

      -- If no compatible adjective exists, evaluate its first actual reading
      -- so the golden validation rule can emit a diagnostic.
      IF v_adj_reading IS NULL THEN
        SELECT r
        INTO v_adj_reading
        FROM jsonb_array_elements(
          coalesce(
            v_adj_token#>'{morphology,readings}',
            '[]'::jsonb
          )
        ) r
        WHERE r->>'source_pos'='adjective'
        ORDER BY r->>'reading_id'
        LIMIT 1;
      END IF;

      IF v_adj_reading IS NOT NULL THEN
        v_adj_selected_id :=
          v_adj_reading->>'reading_id';

        v_selected_morph :=
          jsonb_set(
            v_selected_morph,
            ARRAY[
              (v_adj_token->>'token_index')
            ],
            jsonb_build_object(
              'reading_id',
                v_adj_selected_id,

              'reason',
                'agreement_controller'
            ),
            true
          );
      END IF;

      -- Execute the already-golden agreement rule against GENERATED structure.
      SELECT r.id
      INTO v_agreement_rule_id
      FROM public.grammar_runtime_release_rules rr
      JOIN public.grammar_rules r
        ON r.id=rr.rule_id
      WHERE rr.release_id=v_release_id
        AND rr.is_enabled
        AND r.code=
          'nrg_rt_v1.adjective.agreement.controller_feature_copy.feature_unification'
      LIMIT 1;

      IF v_agreement_rule_id IS NOT NULL
         AND v_adj_reading IS NOT NULL
         AND v_noun_reading IS NOT NULL
      THEN
        v_agreement_actual :=
          public.evaluate_grammar_runtime_rule_v0_1(
            v_agreement_rule_id,
            jsonb_build_object(
              'graph_nodes',
              jsonb_build_array(
                jsonb_build_object(
                  'id','adj',
                  'entity','candidate',
                  'pos','adjective',
                  'features',
                    v_adj_reading->'features'
                ),
                jsonb_build_object(
                  'id','controller',
                  'entity','graph_node',
                  'role','noun_phrase_head',
                  'features',
                    v_controller_features
                )
              ),
              'relations',
              jsonb_build_array(
                jsonb_build_object(
                  'type',
                    'agreement_controller',

                  'source',
                    'adj',

                  'target',
                    'controller'
                )
              )
            )
          );

        v_validation_results :=
          v_validation_results
          || jsonb_build_array(
               jsonb_build_object(
                 'kind','agreement',
                 'source_surface',
                   v_adj_token->>'surface',
                 'controller_surface',
                   v_noun_token->>'surface',
                 'runtime_result',
                   v_agreement_actual
               )
             );

        v_diagnostics :=
          v_diagnostics
          || coalesce(
               v_agreement_actual->'diagnostics',
               '[]'::jsonb
             );
      END IF;
    END IF;
  END LOOP;


  -- ========================================================================
  -- SENTENCE STRUCTURE
  -- ========================================================================

  -- connector field
  SELECT
    (t->>'token_index')::integer,
    t->>'surface'
  INTO
    v_connector_idx,
    v_connector_surface
  FROM jsonb_array_elements(v_tokens) t
  WHERE public.structural_token_has_class_v1(
    t,
    v_connector_class
  )
  ORDER BY (t->>'token_index')::integer
  LIMIT 1;

  -- sentence adverbial
  SELECT
    (t->>'token_index')::integer,
    t->>'surface'
  INTO
    v_adv_idx,
    v_adv_surface
  FROM jsonb_array_elements(v_tokens) t
  WHERE public.structural_token_has_class_v1(
    t,
    v_sentence_adv_class
  )
  ORDER BY (t->>'token_index')::integer
  LIMIT 1;

  -- finite verb hypothesis from normalized morphology.
  SELECT
    (t->>'token_index')::integer,
    t->>'surface',
    mr
  INTO
    v_finite_idx,
    v_finite_surface,
    v_finite_reading
  FROM jsonb_array_elements(v_tokens) t
  CROSS JOIN LATERAL jsonb_array_elements(
    coalesce(
      t#>'{morphology,readings}',
      '[]'::jsonb
    )
  ) mr
  WHERE mr->>'source_pos'='verb'
    AND mr#>>'{features,VerbForm}'='Fin'
  ORDER BY
    (t->>'token_index')::integer,
    mr->>'reading_id'
  LIMIT 1;

  IF v_finite_idx IS NOT NULL THEN
    v_selected_morph :=
      jsonb_set(
        v_selected_morph,
        ARRAY[v_finite_idx::text],
        jsonb_build_object(
          'reading_id',
            v_finite_reading->>'reading_id',
          'reason',
            'finite_predicate_head'
        ),
        true
      );

    -- Subject = closest release-classified subject pronoun before finite,
    -- but after connector when a connector exists.
    SELECT
      (t->>'token_index')::integer,
      t->>'surface'
    INTO
      v_subject_idx,
      v_subject_surface
    FROM jsonb_array_elements(v_tokens) t
    WHERE
      (t->>'token_index')::integer
        < v_finite_idx

      AND (
        v_connector_idx IS NULL
        OR
        (t->>'token_index')::integer
          > v_connector_idx
      )

      AND public.structural_token_has_class_v1(
        t,
        v_subject_class
      )
    ORDER BY
      (t->>'token_index')::integer DESC
    LIMIT 1;

    IF v_subject_idx IS NOT NULL THEN
      v_vp_id :=
        'vp:' || v_finite_idx;

      v_phrases :=
        v_phrases
        || jsonb_build_array(
             jsonb_build_object(
               'id',
                 v_vp_id,

               'type',
                 'VP',

               'head_token_index',
                 v_finite_idx,

               'head_surface',
                 v_finite_surface,

               'role',
                 'predicate',

               'member_token_indices',
                 jsonb_build_array(
                   v_finite_idx
                 )
             )
           );

      v_schema :=
        CASE
          WHEN v_connector_idx IS NOT NULL
          THEN 'B'
          ELSE 'A'
        END;

      v_clauses :=
        v_clauses
        || jsonb_build_array(
             jsonb_strip_nulls(
               jsonb_build_object(
                 'id',
                   'clause:0',

                 'type',
                   'finite',

                 'schema',
                   v_schema,

                 'subject_token_index',
                   v_subject_idx,

                 'subject_surface',
                   v_subject_surface,

                 'predicate_phrase_id',
                   v_vp_id,

                 'finite_token_index',
                   v_finite_idx,

                 'finite_surface',
                   v_finite_surface,

                 'connector_token_index',
                   v_connector_idx,

                 'connector_surface',
                   v_connector_surface,

                 'adverbial_token_index',
                   v_adv_idx,

                 'adverbial_surface',
                   v_adv_surface,

                 'adverbial_role',
                   CASE
                     WHEN v_adv_idx IS NOT NULL
                     THEN 'midfield_adverbial'
                     ELSE NULL
                   END
               )
             )
           );

      -- Execute existing Schema A/B relative-order rule from generated clause.
      IF v_adv_idx IS NOT NULL THEN
        SELECT r.id
        INTO v_schema_a_rule_id
        FROM public.grammar_runtime_release_rules rr
        JOIN public.grammar_rules r
          ON r.id=rr.rule_id
        WHERE rr.release_id=v_release_id
          AND rr.is_enabled
          AND r.code=
            'nrg_rt_v1.word_order.schema_a_b.finite_adverbial.schema_a'
        LIMIT 1;

        SELECT r.id
        INTO v_schema_b_rule_id
        FROM public.grammar_runtime_release_rules rr
        JOIN public.grammar_rules r
          ON r.id=rr.rule_id
        WHERE rr.release_id=v_release_id
          AND rr.is_enabled
          AND r.code=
            'nrg_rt_v1.word_order.schema_a_b.finite_adverbial.schema_b'
        LIMIT 1;

        v_word_order_actual :=
          public.evaluate_grammar_runtime_rule_v0_1(
            CASE
              WHEN v_schema='A'
              THEN v_schema_a_rule_id
              ELSE v_schema_b_rule_id
            END,
            jsonb_build_object(
              'clauses',
              jsonb_build_array(
                jsonb_build_object(
                  'id','clause',
                  'schema',v_schema,
                  'members',
                  jsonb_build_array(
                    jsonb_build_object(
                      'id','finite',
                      'entity','token',
                      'pos','verb',
                      'features',
                        jsonb_build_object(
                          'VerbForm','Fin'
                        ),
                      'position',
                        v_finite_idx
                    ),
                    jsonb_build_object(
                      'id','adv',
                      'entity','span',
                      'field',
                        'midfield_adverbial',
                      'position',
                        v_adv_idx
                    )
                  )
                )
              )
            )
          );

        v_validation_results :=
          v_validation_results
          || jsonb_build_array(
               jsonb_build_object(
                 'kind',
                   'word_order',

                 'schema',
                   v_schema,

                 'runtime_result',
                   v_word_order_actual
               )
             );

        v_diagnostics :=
          v_diagnostics
          || coalesce(
               v_word_order_actual->'diagnostics',
               '[]'::jsonb
             );
      END IF;
    END IF;
  END IF;


  -- ========================================================================
  -- FINITE READING EVIDENCE GUARD
  --
  -- A finite candidate alone is not sufficient evidence to resolve a
  -- finite/infinitive ambiguity. If no finite clause was actually built,
  -- remove the provisional finite reading from selected morphology.
  -- ========================================================================
  IF jsonb_array_length(v_clauses)=0
     AND v_finite_idx IS NOT NULL
  THEN
    v_selected_morph :=
      v_selected_morph - v_finite_idx::text;
  END IF;


  -- ========================================================================
  -- MORPH RESOLUTION PROJECTION
  -- ========================================================================
  FOR v_row IN
    SELECT
      (t->>'token_index')::integer AS token_index,
      t
    FROM jsonb_array_elements(v_tokens) t
    ORDER BY (t->>'token_index')::integer
  LOOP
    v_candidate_reading :=
      v_selected_morph
      -> v_row.token_index::text;

    v_morph_resolutions :=
      v_morph_resolutions
      || jsonb_build_array(
           jsonb_build_object(
             'token_index',
               v_row.token_index,

             'surface',
               v_row.t->>'surface',

             'reading_count',
               coalesce(
                 (
                   v_row.t
                   #>>
                   '{morphology,reading_count}'
                 )::integer,
                 0
               ),

             'selected_reading_id',
               v_candidate_reading->>'reading_id',

             'resolution_status',
               CASE
                 WHEN v_candidate_reading IS NOT NULL
                 THEN 'resolved_by_structure'

                 WHEN coalesce(
                   (
                     v_row.t
                     #>>
                     '{morphology,reading_count}'
                   )::integer,
                   0
                 ) > 1
                 THEN 'ambiguous'

                 WHEN coalesce(
                   (
                     v_row.t
                     #>>
                     '{morphology,reading_count}'
                   )::integer,
                   0
                 ) = 1
                 THEN 'resolved_single'

                 ELSE 'no_morph_reading'
               END,

             'reason',
               v_candidate_reading->>'reason'
           )
         );
  END LOOP;

  RETURN
    jsonb_build_object(
      'mode',
        'structural_shadow',

      'status',
        'ready_structural_shadow',

      'engine_version',
        'grammar-structural-shadow-v1',

      'release_code',
        p_release_code,

      'release_status',
        v_release_status,

      'input_text',
        p_text,

      'tokens',
        v_tokens,

      'language_graph',
        jsonb_build_object(
          'version',
            'language-graph-structural-v1',

          'tokens',
            v_tokens,

          'phrases',
            v_phrases,

          'dependencies',
            v_dependencies,

          'clauses',
            v_clauses,

          'morph_resolutions',
            v_morph_resolutions
        ),

      'validation_results',
        v_validation_results,

      'diagnostics',
        v_diagnostics,

      'rule_matches',
        v_rule_matches
    );
END;
$function$
