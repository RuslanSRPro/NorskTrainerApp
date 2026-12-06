-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pattern_type text, p_pattern jsonb
CREATE OR REPLACE FUNCTION public.validate_runtime_rule_pattern_v1(p_pattern_type text, p_pattern jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
DECLARE
  v_common boolean;
  v_op text;
BEGIN
  IF p_pattern IS NULL OR jsonb_typeof(p_pattern)<>'object' THEN
    RETURN false;
  END IF;

  v_common :=
       p_pattern->>'runtime_ir_version'='1.0'
   AND nullif(trim(p_pattern->>'manifest_code'),'') IS NOT NULL
   AND jsonb_typeof(p_pattern->'bindings')='object'
   AND jsonb_typeof(p_pattern->'condition')='object';

  IF NOT v_common THEN RETURN false; END IF;

  CASE p_pattern_type
    WHEN 'candidate_constraint' THEN
      RETURN nullif(trim(p_pattern->>'binding_ref'),'') IS NOT NULL;

    WHEN 'feature_unification' THEN
      RETURN nullif(trim(p_pattern->>'left_ref'),'') IS NOT NULL
         AND nullif(trim(p_pattern->>'right_ref'),'') IS NOT NULL
         AND jsonb_typeof(p_pattern->'features')='array'
         AND jsonb_array_length(p_pattern->'features')>0;

    WHEN 'relative_order' THEN
      RETURN nullif(trim(p_pattern->>'branch_id'),'') IS NOT NULL
         AND jsonb_typeof(p_pattern->'required_order')='array'
         AND jsonb_array_length(p_pattern->'required_order')>=2;

    WHEN 'phrase_pattern' THEN
      RETURN nullif(trim(p_pattern->>'phrase_type'),'') IS NOT NULL
         AND nullif(trim(p_pattern->>'head_ref'),'') IS NOT NULL
         AND coalesce(p_pattern->>'build_strategy','') IN (
           'head_only',
           'head_plus_left_dependents',
           'finite_head_plus_following_nonfinite'
         );

    WHEN 'graph_pattern' THEN
      v_op := p_pattern->>'graph_operation';
      IF v_op NOT IN (
        'create_relation','assign_role','assign_field','resolve_feature'
      ) THEN RETURN false; END IF;

      IF v_op='create_relation' THEN
        RETURN nullif(trim(p_pattern->>'relation'),'') IS NOT NULL
           AND nullif(trim(p_pattern->>'source_ref'),'') IS NOT NULL
           AND nullif(trim(p_pattern->>'target_ref'),'') IS NOT NULL;
      ELSIF v_op='assign_role' THEN
        RETURN nullif(trim(p_pattern->>'target_ref'),'') IS NOT NULL
           AND nullif(trim(p_pattern->>'role'),'') IS NOT NULL;
      ELSIF v_op='assign_field' THEN
        RETURN nullif(trim(p_pattern->>'target_ref'),'') IS NOT NULL
           AND nullif(trim(p_pattern->>'field'),'') IS NOT NULL;
      ELSE
        RETURN nullif(trim(p_pattern->>'target_ref'),'') IS NOT NULL;
      END IF;

    WHEN 'clause_pattern' THEN
      v_op := p_pattern->>'clause_operation';
      IF v_op NOT IN ('build_finite_clause','assign_schema') THEN
        RETURN false;
      END IF;
      IF v_op='build_finite_clause' THEN
        RETURN nullif(trim(p_pattern->>'subject_ref'),'') IS NOT NULL
           AND nullif(trim(p_pattern->>'predicate_ref'),'') IS NOT NULL;
      ELSE
        RETURN p_pattern->>'schema' IN ('A','B')
           AND jsonb_typeof(p_pattern->'slot_order')='array'
           AND jsonb_array_length(p_pattern->'slot_order')>0;
      END IF;

    WHEN 'dependency_pattern' THEN
      RETURN nullif(trim(p_pattern->>'relation'),'') IS NOT NULL;

    WHEN 'interpretation_rule' THEN
      RETURN jsonb_typeof(p_pattern->'interpretation')='object';

    ELSE
      RETURN false;
  END CASE;
END;
$function$
