-- live definition (pg_get_functiondef), overloads: 1

-- args: p synonym_pair_v1
CREATE OR REPLACE FUNCTION private.synonym_publishable_v1(p synonym_pair_v1)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
 -- D10_synonym_stable_v1 (02.11.2026): clean synonym, relation checks true, BOTH translation fits = match
 -- (one evaluation per card+sense, private.synonym_sense_fit_v1), both cards ready. The AI no longer sets
 -- translation flags inside a pair. Dictionary rule decisions (mutual reference) need the fits as well.
 -- D10_synonym_v12_v1 (04.11.2026, agreed): a v12 decision is published as a clean OR a contextual synonym (the link
 -- carries relation_class); both need replacement in both directions and BOTH translation fits = match. A clean
 -- one also needs the same construction and no restriction. v10 and rule decisions: unchanged (clean only).
 SELECT coalesce(p.status='done'
 AND (p.decision='verified_synonym' OR (p.decision='contextual_synonym' AND p.verifier_version LIKE 'ai:synonym_pair_v12:%'))
 AND (p.verifier_version LIKE 'rule:%'
   OR (p.verifier_version LIKE 'ai:synonym_pair_v12:%'
       AND p.verification_evidence->>'substitution_forward'='true'
       AND p.verification_evidence->>'substitution_reverse'='true'
       AND (p.decision='contextual_synonym' OR (p.verification_evidence->>'same_construction'='true'
            AND p.verification_evidence->>'additional_restriction'='false')))
   OR (p.verifier_version NOT LIKE 'ai:synonym_pair_v12:%' AND
       p.verification_evidence->>'substitution_forward'='true'
   AND p.verification_evidence->>'substitution_reverse'='true'
   AND p.verification_evidence->>'same_construction'='true'
   AND p.verification_evidence->>'additional_restriction'='false'))
 AND EXISTS (SELECT 1 FROM private.synonym_sense_fit_v1 f WHERE f.fit_key = p.verification_evidence->>'source_fit_key' AND f.status='done' AND f.fit='match')
 AND EXISTS (SELECT 1 FROM private.synonym_sense_fit_v1 f WHERE f.fit_key = p.verification_evidence->>'target_fit_key' AND f.status='done' AND f.fit='match')
 AND private.synonym_card_ready_v1(p.source_entity_type,p.source_entity_id)
 AND private.synonym_card_ready_v1(p.target_entity_type,p.target_entity_id),false)
$function$
