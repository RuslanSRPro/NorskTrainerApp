-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ai text, p_pattern text, p_matched_ok boolean, p_fwd boolean, p_rev boolean, p_same boolean, p_restriction boolean, p_has_definitions boolean
CREATE OR REPLACE FUNCTION private.synonym_relation_category_v1(p_ai text, p_pattern text, p_matched_ok boolean, p_fwd boolean, p_rev boolean, p_same boolean, p_restriction boolean, p_has_definitions boolean)
 RETURNS TABLE(final text, guard text)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- D10_synonym_stable_v2 (02.11.2026): the code never RAISES the AI's own category. If the substitution answers
  -- give a more permissive category than the AI named (order: verified > contextual > one_way > near), the answer
  -- contradicts itself -> needs_manual_review (guard ai_category_contradiction). Stricter results are kept.
  SELECT CASE WHEN y.contradiction THEN 'needs_manual_review' ELSE y.final END,
         CASE WHEN y.contradiction THEN 'ai_category_contradiction'
              WHEN y.guard IS NOT NULL THEN y.guard WHEN y.final IS DISTINCT FROM p_ai THEN 'code_category' END
  FROM (SELECT x.final, x.guard,
          (x.guard IS NULL AND p_ai IN ('contextual_synonym','near_synonym','one_way_synonym')
           AND x.final IN ('verified_synonym','contextual_synonym','one_way_synonym','near_synonym')
           AND (CASE x.final WHEN 'verified_synonym' THEN 4 WHEN 'contextual_synonym' THEN 3 WHEN 'one_way_synonym' THEN 2 ELSE 1 END)
             > (CASE p_ai WHEN 'verified_synonym' THEN 4 WHEN 'contextual_synonym' THEN 3 WHEN 'one_way_synonym' THEN 2 ELSE 1 END)) AS contradiction
  FROM (SELECT
    CASE
      WHEN NOT coalesce(p_has_definitions, false) THEN 'needs_manual_review'
      WHEN p_ai IN ('verified_synonym','contextual_synonym','near_synonym','one_way_synonym') THEN
        CASE
          WHEN NOT coalesce(p_matched_ok, false) THEN 'needs_manual_review'
          WHEN p_pattern = 'target_other_sense' THEN 'needs_manual_review'
          WHEN coalesce(p_fwd,false) AND coalesce(p_rev,false) AND coalesce(p_same,false)
               AND NOT coalesce(p_restriction, true) AND p_pattern = 'same_meaning' THEN 'verified_synonym'
          WHEN coalesce(p_fwd,false) AND coalesce(p_rev,false) THEN 'contextual_synonym'
          WHEN coalesce(p_fwd,false) <> coalesce(p_rev,false) THEN 'one_way_synonym'
          ELSE 'near_synonym'
        END
      WHEN p_ai = 'rejected' AND coalesce(p_matched_ok,false) AND p_pattern = 'same_meaning' THEN 'needs_manual_review'
      ELSE p_ai
    END AS final,
    CASE
      WHEN NOT coalesce(p_has_definitions, false) THEN 'target_without_sense_evidence'
      WHEN p_ai IN ('verified_synonym','contextual_synonym','near_synonym','one_way_synonym') AND NOT coalesce(p_matched_ok,false)
        THEN 'synonym_without_matching_definition'
      WHEN p_ai IN ('verified_synonym','contextual_synonym','near_synonym','one_way_synonym') AND p_pattern = 'target_other_sense'
        THEN 'synonym_but_other_sense'
      WHEN p_ai = 'rejected' AND coalesce(p_matched_ok,false) AND p_pattern = 'same_meaning' THEN 'rejected_but_same_meaning'
    END AS guard) x) y;
$function$
