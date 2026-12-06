-- live definition (pg_get_functiondef), overloads: 1

-- args: p_token_index integer, p_surface text, p_normalized text, p_prev_token text, p_next_token text, p_release_id uuid
CREATE OR REPLACE FUNCTION public.build_shadow_token_v1(p_token_index integer, p_surface text, p_normalized text, p_prev_token text, p_next_token text, p_release_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_surface_candidates jsonb := '[]'::jsonb;
  v_surface_count integer := 0;
  v_surface_status text := 'no_candidate';
  v_single_source_pos text := NULL;

  v_grammar_readings jsonb := '[]'::jsonb;
  v_rule_matches jsonb := '[]'::jsonb;

  v_member record;
  v_rule record;
  v_action jsonb;

  v_reading_id text;
  v_derived_from text;
  v_score integer;
  v_protected boolean;
  v_nrg_pos text;

  v_reading_matches jsonb;
  v_reading_count integer;
  v_selected_reading jsonb;
  v_nrg_status text;
BEGIN
  -- ========================================================================
  -- A. Surface resolver candidates
  -- ========================================================================
  SELECT
    coalesce(
      jsonb_agg(
        jsonb_build_object(
          'candidate_id',
            'surface:' || coalesce(r.lexeme_id::text,'none')
            || ':' || coalesce(r.pos,'unknown'),
          'lexeme_id',r.lexeme_id,
          'lemma',r.lemma,
          'source_pos',r.pos,
          'form_types',r.form_types,
          'sources',r.sources,
          'evidence',r.evidence,
          'base_confidence',r.base_confidence,
          'base_priority',r.base_priority,
          'resolver_score',r.score,
          'resolver_trace',r.trace,
          'origin','surface_resolver'
        )
        ORDER BY r.base_priority DESC,r.lemma,r.pos
      ),
      '[]'::jsonb
    ),
    count(*)::integer,
    coalesce(max(r.resolution_status),'no_candidate')
  INTO
    v_surface_candidates,
    v_surface_count,
    v_surface_status
  FROM public.resolve_surface_form_v2(
    p_normalized,
    p_prev_token,
    p_next_token,
    coalesce(public.normalize_surface_form(p_prev_token),'')='å'
  ) r;

  IF v_surface_count=1 THEN
    v_single_source_pos := v_surface_candidates#>>'{0,source_pos}';
  END IF;


  -- ========================================================================
  -- B. Grammar-layer readings
  --
  -- Only lexical classes actually referenced by enabled rules in the release
  -- are injected. This prevents the shadow pipeline from loading unrelated
  -- grammar data.
  -- ========================================================================
  FOR v_member IN
    SELECT DISTINCT
      lc.code AS class_code,
      m.id AS member_id,
      m.lexeme_id,
      coalesce(m.lemma,m.normalized_lemma) AS lemma,
      m.normalized_lemma,
      m.pos,
      m.confidence,
      m.evidence
    FROM public.grammar_runtime_release_rules rr
    JOIN public.grammar_rules r
      ON r.id=rr.rule_id
    JOIN public.grammar_rule_triggers t
      ON t.rule_id=r.id
     AND t.is_active
     AND t.trigger_type='lexical_class'
    JOIN public.grammar_lexical_classes lc
      ON lc.code=t.trigger_key
     AND lc.is_active
    JOIN public.grammar_lexical_class_members m
      ON m.class_id=lc.id
     AND m.is_active
    WHERE rr.release_id=p_release_id
      AND rr.is_enabled
      AND r.pattern_type='candidate_constraint'
      AND m.normalized_lemma=p_normalized
    ORDER BY lc.code,coalesce(m.lemma,m.normalized_lemma),m.pos
  LOOP
    v_reading_id :=
      'grammar:' || v_member.class_code
      || ':' || p_normalized
      || ':' || coalesce(v_member.lexeme_id::text,'none');

    SELECT sc->>'candidate_id'
    INTO v_derived_from
    FROM jsonb_array_elements(v_surface_candidates) sc
    WHERE v_member.lexeme_id IS NOT NULL
      AND sc->>'lexeme_id'=v_member.lexeme_id::text
    LIMIT 1;

    v_score := 0;
    v_protected := false;
    v_nrg_pos := v_member.pos;
    v_reading_matches := '[]'::jsonb;

    -- Execute enabled candidate_constraint rules dispatched by this class.
    FOR v_rule IN
      SELECT
        r.id,
        r.code,
        r.actions,
        r.version,
        r.compiler_version
      FROM public.grammar_runtime_release_rules rr
      JOIN public.grammar_rules r
        ON r.id=rr.rule_id
      JOIN public.grammar_rule_triggers t
        ON t.rule_id=r.id
       AND t.is_active
       AND t.trigger_type='lexical_class'
      WHERE rr.release_id=p_release_id
        AND rr.is_enabled
        AND r.pattern_type='candidate_constraint'
        AND t.trigger_key=v_member.class_code
      ORDER BY r.priority DESC,r.code
    LOOP
      FOR v_action IN
        SELECT a
        FROM jsonb_array_elements(v_rule.actions) a
      LOOP
        CASE v_action->>'action'
          WHEN 'add_candidate_score' THEN
            v_score :=
              v_score + coalesce((v_action->>'delta')::integer,0);

          WHEN 'protect_candidate' THEN
            v_protected := true;

          WHEN 'add_interpretation' THEN
            v_nrg_pos :=
              coalesce(
                v_action#>>'{value,nrg_word_class}',
                v_nrg_pos
              );

          ELSE
            -- V1 shadow lexical slice ignores actions outside this phase.
            NULL;
        END CASE;
      END LOOP;

      v_reading_matches :=
        v_reading_matches ||
        jsonb_build_array(
          jsonb_build_object(
            'rule_id',v_rule.id,
            'rule_code',v_rule.code,
            'pattern_type','candidate_constraint',
            'phase','local_pos_disambiguation',
            'applicable',true,
            'grammar_reading_id',v_reading_id,
            'lexical_class',v_member.class_code,
            'score_delta',v_score,
            'protected',v_protected,
            'nrg_pos',v_nrg_pos,
            'compiler_version',v_rule.compiler_version
          )
        );
    END LOOP;

    v_grammar_readings :=
      v_grammar_readings ||
      jsonb_build_array(
        jsonb_build_object(
          'reading_id',v_reading_id,
          'lexeme_id',v_member.lexeme_id,
          'lemma',v_member.lemma,
          'grammar_pos',v_member.pos,
          'nrg_pos',v_nrg_pos,
          'lexical_classes',jsonb_build_array(v_member.class_code),
          'membership_confidence',v_member.confidence,
          'membership_evidence',v_member.evidence,
          'derived_from_surface_candidate_id',v_derived_from,
          'grammar_score',v_score,
          'protected',v_protected,
          'origin','grammar_lexical_class',
          'rule_evidence',v_reading_matches
        )
      );

    v_rule_matches := v_rule_matches || v_reading_matches;
  END LOOP;


  -- ========================================================================
  -- C. NRG reading resolution
  --
  -- V1 resolves only the trivial single-reading case.
  -- Multi-reading cases remain ambiguous; no arbitrary tie-break.
  -- ========================================================================
  v_reading_count := jsonb_array_length(v_grammar_readings);

  IF v_reading_count=1 THEN
    v_selected_reading := v_grammar_readings->0;
    v_nrg_status := 'resolved_single_grammar_reading';
  ELSIF v_reading_count=0 THEN
    v_selected_reading := NULL;
    v_nrg_status := 'no_grammar_reading';
  ELSE
    v_selected_reading := NULL;
    v_nrg_status := 'ambiguous_grammar_readings';
  END IF;


  RETURN jsonb_build_object(
    'token_index',p_token_index,
    'surface',p_surface,
    'normalized',p_normalized,

    'surface_resolution',jsonb_build_object(
      'candidate_count',v_surface_count,
      'resolution_status',v_surface_status,
      'selected_source_pos',
        CASE WHEN v_surface_count=1 THEN v_single_source_pos ELSE NULL END,
      'candidates',v_surface_candidates
    ),

    'grammar_readings',v_grammar_readings,

    'nrg_resolution',jsonb_build_object(
      'reading_count',v_reading_count,
      'resolution_status',v_nrg_status,
      'selected_reading_id',
        CASE
          WHEN v_selected_reading IS NULL THEN NULL
          ELSE v_selected_reading->>'reading_id'
        END,
      'selected_nrg_pos',
        CASE
          WHEN v_selected_reading IS NULL THEN NULL
          ELSE v_selected_reading->>'nrg_pos'
        END
    ),

    'rule_matches',v_rule_matches
  );
END;
$function$
