-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pattern_type text, p_pattern jsonb
CREATE OR REPLACE FUNCTION public.validate_grammar_rule_pattern(p_pattern_type text, p_pattern jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
DECLARE
  v_slots jsonb;
  v_subject jsonb;
  v_predicate jsonb;
  v_scope text;
  v_source jsonb;
  v_target jsonb;
  v_source_entity text;
  v_target_entity text;
BEGIN
  IF p_pattern IS NULL OR jsonb_typeof(p_pattern) <> 'object' THEN
    RETURN false;
  END IF;

  CASE p_pattern_type

    -- Legacy V0/V1 types -----------------------------------------------------
    WHEN 'token_sequence' THEN
      v_slots := p_pattern -> 'slots';
      RETURN
        jsonb_typeof(v_slots) = 'array'
        AND jsonb_array_length(v_slots) > 0
        AND NOT EXISTS (
          SELECT 1
          FROM jsonb_array_elements(v_slots) AS slot
          WHERE jsonb_typeof(slot) <> 'object'
             OR nullif(trim(slot ->> 'slot'), '') IS NULL
        );

    WHEN 'clause_sequence' THEN
      v_subject := p_pattern -> 'subject';
      v_predicate := p_pattern -> 'predicate';

      RETURN
        jsonb_typeof(v_subject) = 'object'
        AND nullif(trim(v_subject ->> 'lexical_class'),'') IS NOT NULL
        AND jsonb_typeof(v_predicate) = 'object'
        AND (
          NOT (p_pattern ? 'max_gap')
          OR jsonb_typeof(p_pattern -> 'max_gap') = 'number'
        )
        AND (
          NOT (v_predicate ? 'required')
          OR jsonb_typeof(v_predicate -> 'required') = 'boolean'
        )
        AND (
          NOT (v_predicate ? 'requires_finite_member')
          OR jsonb_typeof(v_predicate -> 'requires_finite_member') = 'boolean'
        )
        AND (
          NOT (v_predicate ? 'finite_member_role')
          OR nullif(trim(v_predicate ->> 'finite_member_role'),'') IS NOT NULL
        )
        AND (
          NOT (v_predicate ? 'construction_type')
          OR nullif(trim(v_predicate ->> 'construction_type'),'') IS NOT NULL
        );

    WHEN 'dependency_sequence' THEN
      v_scope := nullif(trim(p_pattern ->> 'scope'),'');
      v_source := p_pattern -> 'source';
      v_target := p_pattern -> 'target';

      IF v_scope IS NULL OR v_scope NOT IN (
        'sentence','clause','predicate','construction'
      ) THEN RETURN false; END IF;

      IF jsonb_typeof(v_source) <> 'object'
         OR jsonb_typeof(v_target) <> 'object'
      THEN RETURN false; END IF;

      v_source_entity := nullif(trim(v_source ->> 'entity'),'');
      v_target_entity := nullif(trim(v_target ->> 'entity'),'');

      IF v_source_entity IS NULL OR v_target_entity IS NULL THEN
        RETURN false;
      END IF;

      IF v_source_entity NOT IN (
        'clause_subject','clause_predicate','predicate_head',
        'predicate_member','token','subject','object'
      ) THEN RETURN false; END IF;

      IF v_target_entity NOT IN (
        'clause_subject','clause_predicate','predicate_head',
        'predicate_member','token','subject','object'
      ) THEN RETURN false; END IF;

      IF (v_source ? 'required'
          AND jsonb_typeof(v_source -> 'required') <> 'boolean')
      THEN RETURN false; END IF;

      IF (v_target ? 'required'
          AND jsonb_typeof(v_target -> 'required') <> 'boolean')
      THEN RETURN false; END IF;

      RETURN true;

    -- Runtime IR V1 compiled types -----------------------------------------
    WHEN 'candidate_constraint',
         'feature_unification',
         'relative_order',
         'graph_pattern',
         'phrase_pattern',
         'clause_pattern',
         'dependency_pattern',
         'interpretation_rule'
    THEN
      RETURN public.validate_runtime_rule_pattern_v1(
        p_pattern_type,p_pattern
      );

    ELSE
      RETURN false;
  END CASE;
END;
$function$
