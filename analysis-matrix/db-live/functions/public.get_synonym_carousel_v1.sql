-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.get_synonym_carousel_v1(p_lexeme_id uuid)
 RETURNS TABLE(card_id uuid, lemma text, pos text, decision text, target_entity_type text, target_entity_id uuid, reason text, confidence text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH rel AS (
    SELECT r.target_text, r.target_entity_type, r.target_entity_id, r.relation_class, r.confidence,
           r.verification_evidence
    FROM public.authoritative_semantic_relations r
    WHERE p_lexeme_id IS NOT NULL
      AND r.relation_type = 'synonym'
      AND (NOT public.d10_synonym_publication_on_v1() OR r.status = 'verified')
      AND ((r.source_entity_type = 'lexeme' AND r.source_entity_id = p_lexeme_id)
        OR (r.source_entity_type = 'expression'
            AND r.source_entity_id IN (SELECT x.id FROM public.expression_catalog x WHERE x.lexeme_id = p_lexeme_id)))
  ), card AS (
    SELECT rel.*,
           CASE WHEN rel.target_entity_type = 'lexeme' THEN rel.target_entity_id
                WHEN rel.target_entity_type = 'expression' THEN (SELECT x.lexeme_id FROM public.expression_catalog x WHERE x.id = rel.target_entity_id)
           END AS cid
    FROM rel
  )
  SELECT DISTINCT ON (coalesce(c.cid::text, lower(c.target_text)))
         c.cid, c.target_text, coalesce(l.pos, CASE WHEN c.target_entity_type = 'expression' THEN 'expression' END),
         c.relation_class, c.target_entity_type, c.target_entity_id,
         (SELECT e->>'reason' FROM jsonb_array_elements(CASE WHEN jsonb_typeof(c.verification_evidence->'pairs') = 'array'
                 THEN c.verification_evidence->'pairs' ELSE '[]'::jsonb END) e WHERE e->>'reason' IS NOT NULL LIMIT 1),
         c.confidence::text
  FROM card c LEFT JOIN public.lexemes l ON l.id = c.cid
  WHERE c.cid IS DISTINCT FROM p_lexeme_id
  ORDER BY coalesce(c.cid::text, lower(c.target_text)),
           (c.relation_class = 'verified_synonym') DESC, c.confidence::text DESC NULLS LAST;
$function$
