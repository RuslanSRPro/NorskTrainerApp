-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.get_stranded_expression_candidates(p_limit integer DEFAULT 25)
 RETURNS TABLE(id uuid, source_entity_type text, source_entity_id uuid, target_text text, target_entity_id uuid, source text, confidence text, evidence jsonb)
 LANGUAGE sql
 STABLE
AS $function$
  SELECT r.id, r.source_entity_type, r.source_entity_id, r.target_text,
         r.target_entity_id, r.source, r.confidence, r.evidence
  FROM authoritative_semantic_relations r
  WHERE r.relation_type = 'has_expression'
    AND r.status = 'candidate'
    AND r.target_entity_id IS NOT NULL
    AND NOT EXISTS (
      SELECT 1 FROM expression_catalog ec WHERE ec.id = r.target_entity_id
    )
  ORDER BY r.created_at ASC
  LIMIT p_limit;
$function$
