-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_card_evidence_score_v1(p_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT (CASE WHEN private.d10_catalog_registered_anchor_v2(p_id) THEN 50000
              WHEN private.d10_identity_has_own_record_v2(p_id) THEN 40000 ELSE 0 END)
 + coalesce((SELECT stars*100 FROM public.verification_stars_v1 WHERE entity_type='lexeme' AND entity_id=p_id),0)
 + coalesce((SELECT sum(points)::integer FROM(SELECT max(CASE WHEN t.language_code='uk' THEN 30 ELSE 15 END) points
   FROM public.entity_translations t WHERE t.lexeme_id=p_id AND t.language_code IN ('uk','en')
    AND t.translation_type IN ('primary','expression_primary') AND nullif(btrim(t.translation),'') IS NOT NULL
    AND (t.source IN ('manual','lexin') OR t.enrichment_evidence->'review'->>'status'='accepted') GROUP BY t.language_code) q),0)
 + CASE WHEN EXISTS(SELECT 1 FROM public.entity_examples e WHERE e.lexeme_id=p_id AND e.language_code='nb'
   AND nullif(btrim(e.example_text),'') IS NOT NULL AND nullif(btrim(e.translation_uk),'') IS NOT NULL
   AND(e.source IN ('manual','lexin') OR e.enrichment_evidence->'review'->>'status'='accepted')) THEN 10 ELSE 0 END;
$function$
