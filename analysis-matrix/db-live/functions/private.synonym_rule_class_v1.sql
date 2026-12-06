-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ev jsonb, p_rules text
CREATE OR REPLACE FUNCTION private.synonym_rule_class_v1(p_ev jsonb, p_rules text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
DECLARE d jsonb := p_ev->'v11_answer'; g_guard text := nullif(p_ev->>'guard', ''); g_final text := p_ev->>'model_class';
  g_md numeric; fwd boolean; rev boolean; added boolean; md text; diff boolean; light boolean; heavy boolean;
  v_first text; v_vote text;
BEGIN
  IF d IS NULL OR jsonb_typeof(d) <> 'object' THEN RETURN NULL; END IF;
  g_md := CASE WHEN jsonb_typeof(p_ev->'matched_definition') = 'number' THEN (p_ev->>'matched_definition')::numeric END;
  IF p_rules = 'r12' THEN
    IF g_guard IS NOT NULL AND g_guard NOT IN ('ai_category_contradiction', 'code_category', 'meaning_difference') THEN RETURN g_final; END IF;
  ELSIF p_rules = 'r13' THEN
    IF NOT (d ? 'register_kind') THEN RETURN NULL; END IF;
    -- 'votes_disagree' replaces the guard when the second answer disagreed: the first answer was clean then
    IF g_guard = 'votes_disagree' THEN
      RETURN CASE WHEN p_ev->>'vote_class' IN ('verified_synonym', 'contextual_synonym') THEN p_ev->>'vote_class' ELSE 'needs_manual_review' END;
    END IF;
    IF g_guard IS NOT NULL AND g_guard NOT IN ('ai_category_contradiction', 'code_category', 'meaning_difference', 'added_component') THEN
      -- the guard decides the first answer; a clean one still needs the second answer (as in the edge function)
      IF g_final IS DISTINCT FROM 'verified_synonym' THEN RETURN g_final; END IF;
      v_vote := p_ev->>'vote_class';
      IF v_vote IS NULL THEN RETURN NULL; END IF;
      RETURN CASE WHEN v_vote IN ('verified_synonym', 'contextual_synonym') THEN v_vote ELSE 'needs_manual_review' END;
    END IF;
  ELSE
    RETURN NULL;
  END IF;
  IF coalesce(g_md, -1) < 0 OR d->>'decision' = 'rejected' THEN RETURN 'rejected'; END IF;
  fwd := d->'substitution_forward' = 'true'::jsonb;
  rev := d->'substitution_reverse' = 'true'::jsonb;
  IF NOT fwd AND NOT rev THEN RETURN CASE WHEN d->>'decision' = 'near_synonym' THEN 'near_synonym' ELSE 'rejected' END; END IF;
  IF fwd <> rev THEN RETURN 'one_way_synonym'; END IF;
  md := regexp_replace(coalesce(d->>'meaning_difference', ''), '^\\s+|\\s+$', '', 'g');
  IF p_rules = 'r12' THEN
    added := coalesce(d->>'added_component', 'none') <> 'none';
    diff := md <> '' AND md !~* '^(none|no|nothing|ingen|-)\\.?$';
    IF added OR d->'additional_restriction' = 'true'::jsonb OR diff OR d->'same_construction' = 'false'::jsonb THEN RETURN 'contextual_synonym'; END IF;
    RETURN 'verified_synonym';
  END IF;
  light := d->>'register_kind' = 'colloquial' AND coalesce(d->>'added_component', 'none') IN ('none', 'register');
  added := coalesce(d->>'added_component', 'none') <> 'none' AND NOT light;
  diff := NOT light AND md <> '' AND md !~* '^(none|no|nothing|ingen|-)\\.?$';
  heavy := coalesce(d->>'register_kind', 'none') IN ('formal', 'literary_or_archaic', 'regional', 'technical', 'unknown');
  v_first := CASE WHEN added OR heavy OR d->'additional_restriction' = 'true'::jsonb OR diff OR d->'same_construction' = 'false'::jsonb
    THEN 'contextual_synonym' ELSE 'verified_synonym' END;
  IF v_first <> 'verified_synonym' THEN RETURN v_first; END IF;
  v_vote := p_ev->>'vote_class';
  IF v_vote IS NULL THEN RETURN NULL; END IF;
  RETURN CASE WHEN v_vote IN ('verified_synonym', 'contextual_synonym') THEN v_vote ELSE 'needs_manual_review' END;
END
$function$
