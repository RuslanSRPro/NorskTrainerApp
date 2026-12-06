-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_compound_candidates_for_lexemes_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(id uuid, source_entity_type text, source_entity_id uuid, target_text text, source text, confidence text, evidence jsonb, urls jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT r.id, r.source_entity_type, r.source_entity_id, r.target_text, r.source,
         r.confidence, r.evidence, r.urls
  FROM public.authoritative_semantic_relations r
  WHERE r.status = 'candidate'
    AND r.relation_type = 'compound_component_candidate'
    AND r.source_entity_type = 'lexeme'
    AND r.source_entity_id = ANY (p_lexeme_ids)
  ORDER BY r.created_at, r.id;
$function$
