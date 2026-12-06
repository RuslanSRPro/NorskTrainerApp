-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.runtime_release_lexical_class_codes_v1(p_release_code text)
 RETURNS TABLE(class_code text, relevance_sources text[])
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_release_id uuid;
BEGIN
  SELECT id
  INTO v_release_id
  FROM public.grammar_runtime_releases
  WHERE code=p_release_code;

  IF v_release_id IS NULL THEN
    RAISE EXCEPTION 'Runtime release % not found',p_release_code;
  END IF;

  RETURN QUERY
  WITH class_refs AS (
    SELECT DISTINCT
      t.trigger_key AS class_code,
      'trigger'::text AS relevance_source
    FROM public.grammar_runtime_release_rules rr
    JOIN public.grammar_rule_triggers t
      ON t.rule_id=rr.rule_id
     AND t.is_active
     AND t.trigger_type='lexical_class'
    WHERE rr.release_id=v_release_id
      AND rr.is_enabled

    UNION ALL

    SELECT DISTINCT
      d.value AS class_code,
      'dependency'::text AS relevance_source
    FROM public.grammar_runtime_release_rules rr
    JOIN public.grammar_runtime_manifests m
      ON m.id=rr.manifest_id
    CROSS JOIN LATERAL jsonb_array_elements_text(
      coalesce(m.dependencies->'lexical_classes','[]'::jsonb)
    ) d(value)
    WHERE rr.release_id=v_release_id
      AND rr.is_enabled
  )
  SELECT
    cr.class_code,
    array_agg(DISTINCT cr.relevance_source ORDER BY cr.relevance_source)::text[]
  FROM class_refs cr
  GROUP BY cr.class_code
  ORDER BY cr.class_code;
END;
$function$
