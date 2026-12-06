-- live definition (pg_get_functiondef), overloads: 1

-- args: p_legacy_projection jsonb, p_shadow_projection jsonb
CREATE OR REPLACE FUNCTION public.compare_grammar_shadow_v2(p_legacy_projection jsonb, p_shadow_projection jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
DECLARE
  v_legacy_tokens jsonb :=
    coalesce(p_legacy_projection->'tokens','[]'::jsonb);

  v_shadow_tokens jsonb :=
    coalesce(p_shadow_projection->'tokens','[]'::jsonb);

  v_raw_surface_mismatch integer := 0;
  v_normalized_surface_mismatch integer := 0;

  v_pos_agree integer := 0;
  v_pos_disagree_total integer := 0;
  v_pos_disagree_nrg integer := 0;
  v_pos_disagree_review integer := 0;

  v_legacy_selected_shadow_unresolved integer := 0;
  v_shadow_selected_legacy_unresolved integer := 0;
  v_both_unresolved integer := 0;

  v_legacy_clause integer :=
    coalesce((p_legacy_projection->>'clause_count')::integer,0);
  v_shadow_clause integer :=
    coalesce((p_shadow_projection->>'clause_count')::integer,0);

  v_legacy_subject integer :=
    coalesce((p_legacy_projection->>'subject_count')::integer,0);
  v_shadow_subject integer :=
    coalesce((p_shadow_projection->>'subject_count')::integer,0);

  v_legacy_predicate integer :=
    coalesce((p_legacy_projection->>'predicate_count')::integer,0);
  v_shadow_predicate integer :=
    coalesce((p_shadow_projection->>'predicate_count')::integer,0);

  v_legacy_dependency integer :=
    coalesce((p_legacy_projection->>'dependency_count')::integer,0);
  v_shadow_dependency integer :=
    coalesce((p_shadow_projection->>'dependency_count')::integer,0);

  v_legacy_dependency_relations jsonb := '[]'::jsonb;
  v_shadow_dependency_relations jsonb := '[]'::jsonb;

  v_shadow_phrase_count integer :=
    coalesce((p_shadow_projection->>'phrase_count')::integer,0);
  v_shadow_phrase_types jsonb := '[]'::jsonb;
  v_shadow_phrase_roles jsonb := '[]'::jsonb;

  v_shadow_morph_ambiguous integer := 0;
  v_shadow_morph_resolved_single integer := 0;
  v_shadow_morph_resolved_by_structure integer := 0;
  v_shadow_morph_no_reading integer := 0;
  v_shadow_morph_other integer := 0;

  v_shadow_new_diag jsonb := '[]'::jsonb;
  v_legacy_new_diag jsonb := '[]'::jsonb;

  v_labels text[] := ARRAY[]::text[];
  v_classification text;
BEGIN
  -- ------------------------------------------------------------------------
  -- Token alignment + POS
  -- ------------------------------------------------------------------------
  WITH aligned AS (
    SELECT
      coalesce(l.ord,s.ord) AS ord,
      l.t AS legacy_token,
      s.t AS shadow_token
    FROM jsonb_array_elements(v_legacy_tokens)
         WITH ORDINALITY l(t,ord)
    FULL OUTER JOIN jsonb_array_elements(v_shadow_tokens)
         WITH ORDINALITY s(t,ord)
      ON s.ord=l.ord
  )
  SELECT
    count(*) FILTER (
      WHERE coalesce(legacy_token->>'surface','')
            IS DISTINCT FROM
            coalesce(shadow_token->>'surface','')
    ),

    count(*) FILTER (
      WHERE coalesce(
              legacy_token->>'normalized_surface',
              public.normalize_surface_form(legacy_token->>'surface'),
              ''
            )
            IS DISTINCT FROM
            coalesce(
              shadow_token->>'normalized_surface',
              public.normalize_surface_form(shadow_token->>'surface'),
              ''
            )
    ),

    count(*) FILTER (
      WHERE nullif(legacy_token->>'selected_pos','') IS NOT NULL
        AND nullif(shadow_token->>'selected_pos','') IS NOT NULL
        AND legacy_token->>'selected_pos'=shadow_token->>'selected_pos'
    ),

    count(*) FILTER (
      WHERE nullif(legacy_token->>'selected_pos','') IS NOT NULL
        AND nullif(shadow_token->>'selected_pos','') IS NOT NULL
        AND legacy_token->>'selected_pos'<>shadow_token->>'selected_pos'
    ),

    count(*) FILTER (
      WHERE nullif(legacy_token->>'selected_pos','') IS NOT NULL
        AND nullif(shadow_token->>'selected_pos','') IS NOT NULL
        AND legacy_token->>'selected_pos'<>shadow_token->>'selected_pos'
        AND shadow_token->>'selection_status'='nrg_resolved'
    ),

    count(*) FILTER (
      WHERE nullif(legacy_token->>'selected_pos','') IS NOT NULL
        AND nullif(shadow_token->>'selected_pos','') IS NOT NULL
        AND legacy_token->>'selected_pos'<>shadow_token->>'selected_pos'
        AND coalesce(shadow_token->>'selection_status','')<>'nrg_resolved'
    ),

    count(*) FILTER (
      WHERE nullif(legacy_token->>'selected_pos','') IS NOT NULL
        AND nullif(shadow_token->>'selected_pos','') IS NULL
    ),

    count(*) FILTER (
      WHERE nullif(legacy_token->>'selected_pos','') IS NULL
        AND nullif(shadow_token->>'selected_pos','') IS NOT NULL
    ),

    count(*) FILTER (
      WHERE nullif(legacy_token->>'selected_pos','') IS NULL
        AND nullif(shadow_token->>'selected_pos','') IS NULL
    )

  INTO
    v_raw_surface_mismatch,
    v_normalized_surface_mismatch,
    v_pos_agree,
    v_pos_disagree_total,
    v_pos_disagree_nrg,
    v_pos_disagree_review,
    v_legacy_selected_shadow_unresolved,
    v_shadow_selected_legacy_unresolved,
    v_both_unresolved
  FROM aligned;


  -- ------------------------------------------------------------------------
  -- Dependency relation signatures
  -- ------------------------------------------------------------------------
  SELECT coalesce(
    jsonb_agg(rel ORDER BY rel),
    '[]'::jsonb
  )
  INTO v_legacy_dependency_relations
  FROM (
    SELECT DISTINCT d->>'relation' AS rel
    FROM jsonb_array_elements(
      coalesce(
        p_legacy_projection->'dependencies',
        '[]'::jsonb
      )
    ) d
    WHERE nullif(d->>'relation','') IS NOT NULL
  ) q;


  SELECT coalesce(
    jsonb_agg(rel ORDER BY rel),
    '[]'::jsonb
  )
  INTO v_shadow_dependency_relations
  FROM (
    SELECT DISTINCT
      coalesce(
        nullif(d->>'relation',''),
        nullif(d->>'type',''),
        nullif(d->>'dependency_type','')
      ) AS rel
    FROM jsonb_array_elements(
      coalesce(
        p_shadow_projection->'dependencies',
        '[]'::jsonb
      )
    ) d
    WHERE coalesce(
      nullif(d->>'relation',''),
      nullif(d->>'type',''),
      nullif(d->>'dependency_type','')
    ) IS NOT NULL
  ) q;


  -- ------------------------------------------------------------------------
  -- Structural phrase observability
  -- ------------------------------------------------------------------------
  SELECT coalesce(
    jsonb_agg(v ORDER BY v),
    '[]'::jsonb
  )
  INTO v_shadow_phrase_types
  FROM (
    SELECT DISTINCT p->>'type' AS v
    FROM jsonb_array_elements(
      coalesce(
        p_shadow_projection->'phrases',
        '[]'::jsonb
      )
    ) p
    WHERE nullif(p->>'type','') IS NOT NULL
  ) q;


  SELECT coalesce(
    jsonb_agg(v ORDER BY v),
    '[]'::jsonb
  )
  INTO v_shadow_phrase_roles
  FROM (
    SELECT DISTINCT p->>'role' AS v
    FROM jsonb_array_elements(
      coalesce(
        p_shadow_projection->'phrases',
        '[]'::jsonb
      )
    ) p
    WHERE nullif(p->>'role','') IS NOT NULL
  ) q;


  -- ------------------------------------------------------------------------
  -- Morph-resolution observability
  -- ------------------------------------------------------------------------
  SELECT
    count(*) FILTER (
      WHERE m->>'resolution_status'='ambiguous'
    ),
    count(*) FILTER (
      WHERE m->>'resolution_status'='resolved_single'
    ),
    count(*) FILTER (
      WHERE m->>'resolution_status'='resolved_by_structure'
    ),
    count(*) FILTER (
      WHERE m->>'resolution_status'='no_morph_reading'
    ),
    count(*) FILTER (
      WHERE coalesce(m->>'resolution_status','')
            NOT IN (
              'ambiguous',
              'resolved_single',
              'resolved_by_structure',
              'no_morph_reading'
            )
    )
  INTO
    v_shadow_morph_ambiguous,
    v_shadow_morph_resolved_single,
    v_shadow_morph_resolved_by_structure,
    v_shadow_morph_no_reading,
    v_shadow_morph_other
  FROM jsonb_array_elements(
    coalesce(
      p_shadow_projection->'morph_resolutions',
      '[]'::jsonb
    )
  ) m;


  -- ------------------------------------------------------------------------
  -- Diagnostics
  -- ------------------------------------------------------------------------
  SELECT coalesce(
    jsonb_agg(code ORDER BY code),
    '[]'::jsonb
  )
  INTO v_shadow_new_diag
  FROM (
    SELECT s.value #>> '{}' AS code
    FROM jsonb_array_elements(
      coalesce(
        p_shadow_projection->'diagnostic_codes',
        '[]'::jsonb
      )
    ) s
    WHERE NOT EXISTS (
      SELECT 1
      FROM jsonb_array_elements(
        coalesce(
          p_legacy_projection->'diagnostic_codes',
          '[]'::jsonb
        )
      ) l
      WHERE l.value=s.value
    )
  ) q;


  SELECT coalesce(
    jsonb_agg(code ORDER BY code),
    '[]'::jsonb
  )
  INTO v_legacy_new_diag
  FROM (
    SELECT l.value #>> '{}' AS code
    FROM jsonb_array_elements(
      coalesce(
        p_legacy_projection->'diagnostic_codes',
        '[]'::jsonb
      )
    ) l
    WHERE NOT EXISTS (
      SELECT 1
      FROM jsonb_array_elements(
        coalesce(
          p_shadow_projection->'diagnostic_codes',
          '[]'::jsonb
        )
      ) s
      WHERE s.value=l.value
    )
  ) q;


  -- ------------------------------------------------------------------------
  -- Labels
  -- ------------------------------------------------------------------------
  IF v_normalized_surface_mismatch>0
     OR jsonb_array_length(v_legacy_tokens)
        <> jsonb_array_length(v_shadow_tokens)
  THEN
    v_labels := array_append(
      v_labels,
      'tokenization_mismatch'
    );
  END IF;


  IF v_pos_disagree_nrg>0 THEN
    v_labels := array_append(
      v_labels,
      'nrg_authoritative_pos_override'
    );
  END IF;


  IF v_pos_disagree_review>0 THEN
    v_labels := array_append(
      v_labels,
      'pos_disagreement_review'
    );
  END IF;


  IF v_legacy_selected_shadow_unresolved>0 THEN
    v_labels := array_append(
      v_labels,
      'shadow_more_conservative'
    );
  END IF;


  IF v_shadow_selected_legacy_unresolved>0 THEN
    v_labels := array_append(
      v_labels,
      'shadow_coverage_gain'
    );
  END IF;


  -- Clause direction.
  IF v_legacy_clause>v_shadow_clause THEN
    v_labels := array_append(
      v_labels,
      'shadow_clause_gap'
    );

  ELSIF v_shadow_clause>v_legacy_clause THEN
    v_labels := array_append(
      v_labels,
      'shadow_clause_gain'
    );
  END IF;


  -- Subject direction.
  IF v_legacy_subject>v_shadow_subject THEN
    v_labels := array_append(
      v_labels,
      'shadow_subject_gap'
    );

  ELSIF v_shadow_subject>v_legacy_subject THEN
    v_labels := array_append(
      v_labels,
      'shadow_subject_gain'
    );
  END IF;


  -- Predicate direction.
  IF v_legacy_predicate>v_shadow_predicate THEN
    v_labels := array_append(
      v_labels,
      'shadow_predicate_gap'
    );

  ELSIF v_shadow_predicate>v_legacy_predicate THEN
    v_labels := array_append(
      v_labels,
      'shadow_predicate_gain'
    );
  END IF;


  -- Dependency direction.
  IF v_legacy_dependency>v_shadow_dependency THEN
    v_labels := array_append(
      v_labels,
      'shadow_dependency_gap'
    );

  ELSIF v_shadow_dependency>v_legacy_dependency THEN
    v_labels := array_append(
      v_labels,
      'shadow_dependency_gain'
    );

  ELSIF v_legacy_dependency=v_shadow_dependency
        AND v_legacy_dependency>0
        AND v_legacy_dependency_relations
            IS DISTINCT FROM
            v_shadow_dependency_relations
  THEN
    v_labels := array_append(
      v_labels,
      'dependency_relation_mismatch'
    );
  END IF;


  IF jsonb_array_length(v_shadow_new_diag)>0 THEN
    v_labels := array_append(
      v_labels,
      'shadow_additional_diagnostic'
    );
  END IF;


  IF jsonb_array_length(v_legacy_new_diag)>0 THEN
    v_labels := array_append(
      v_labels,
      'legacy_additional_diagnostic'
    );
  END IF;


  -- ------------------------------------------------------------------------
  -- Classification
  --
  -- A single label remains the classification.
  -- Multiple independent signals become mixed_review.
  -- No signals = strict parity under V2.2.
  -- ------------------------------------------------------------------------
  IF cardinality(v_labels)=0 THEN
    v_classification := 'parity';
    v_labels := ARRAY['parity']::text[];

  ELSIF cardinality(v_labels)=1 THEN
    v_classification := v_labels[1];

  ELSE
    v_classification := 'mixed_review';
  END IF;


  RETURN jsonb_build_object(
    'comparison_version',
      'grammar-shadow-comparison-v2.2',

    'classification',
      v_classification,

    'labels',
      to_jsonb(v_labels),

    'strict_parity',
      (v_classification='parity'),

    'token_metrics',
      jsonb_build_object(
        'legacy_token_count',
          jsonb_array_length(v_legacy_tokens),

        'shadow_token_count',
          jsonb_array_length(v_shadow_tokens),

        'raw_surface_mismatch_count',
          v_raw_surface_mismatch,

        'normalized_surface_mismatch_count',
          v_normalized_surface_mismatch,

        'surface_mismatch_count',
          v_normalized_surface_mismatch,

        'pos_agreement_count',
          v_pos_agree,

        'pos_disagreement_count',
          v_pos_disagree_total,

        'nrg_authoritative_pos_override_count',
          v_pos_disagree_nrg,

        'pos_disagreement_review_count',
          v_pos_disagree_review,

        'legacy_selected_shadow_unresolved',
          v_legacy_selected_shadow_unresolved,

        'shadow_selected_legacy_unresolved',
          v_shadow_selected_legacy_unresolved,

        'both_unresolved_count',
          v_both_unresolved
      ),

    'structure_metrics',
      jsonb_build_object(
        'legacy_clause_count',
          v_legacy_clause,

        'shadow_clause_count',
          v_shadow_clause,

        'legacy_subject_count',
          v_legacy_subject,

        'shadow_subject_count',
          v_shadow_subject,

        'legacy_predicate_count',
          v_legacy_predicate,

        'shadow_predicate_count',
          v_shadow_predicate,

        'legacy_dependency_count',
          v_legacy_dependency,

        'shadow_dependency_count',
          v_shadow_dependency,

        'legacy_dependency_relations',
          v_legacy_dependency_relations,

        'shadow_dependency_relations',
          v_shadow_dependency_relations,

        'shadow_schemas',
          coalesce(
            p_shadow_projection->'schemas',
            '[]'::jsonb
          ),

        'shadow_phrase_count',
          v_shadow_phrase_count,

        'shadow_phrase_types',
          v_shadow_phrase_types,

        'shadow_phrase_roles',
          v_shadow_phrase_roles
      ),

    'morphology_metrics',
      jsonb_build_object(
        'shadow_ambiguous_count',
          v_shadow_morph_ambiguous,

        'shadow_resolved_single_count',
          v_shadow_morph_resolved_single,

        'shadow_resolved_by_structure_count',
          v_shadow_morph_resolved_by_structure,

        'shadow_no_morph_reading_count',
          v_shadow_morph_no_reading,

        'shadow_other_resolution_count',
          v_shadow_morph_other,

        'shadow_resolutions',
          coalesce(
            p_shadow_projection->'morph_resolutions',
            '[]'::jsonb
          )
      ),

    'diagnostic_metrics',
      jsonb_build_object(
        'legacy_codes',
          coalesce(
            p_legacy_projection->'diagnostic_codes',
            '[]'::jsonb
          ),

        'shadow_codes',
          coalesce(
            p_shadow_projection->'diagnostic_codes',
            '[]'::jsonb
          ),

        'shadow_only_codes',
          v_shadow_new_diag,

        'legacy_only_codes',
          v_legacy_new_diag
      )
  );
END;
$function$
