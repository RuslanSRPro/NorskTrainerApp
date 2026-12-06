-- live definition (pg_get_functiondef), overloads: 1

-- args: p synonym_pair_v1
CREATE OR REPLACE FUNCTION private.synonym_pair_counts_v1(p synonym_pair_v1)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT private.synonym_publishable_v1(p)
    AND NOT EXISTS (SELECT 1 FROM public.synonym_pair_v1 q
      WHERE q.status = 'done' AND q.decision IS NOT NULL
        AND q.source_entity_type = p.target_entity_type AND q.source_entity_id = p.target_entity_id
        AND q.target_entity_type = p.source_entity_type AND q.target_entity_id = p.source_entity_id
        AND q.verification_evidence->>'source_sense_key' = p.verification_evidence->>'target_sense_key'
        AND q.verification_evidence->>'target_sense_key' = p.verification_evidence->>'source_sense_key'
        AND EXISTS (SELECT 1 FROM public.synonym_candidate_queue c WHERE c.id = q.candidate_id AND c.source_active)
        AND NOT private.synonym_publishable_v1(q));
$function$
