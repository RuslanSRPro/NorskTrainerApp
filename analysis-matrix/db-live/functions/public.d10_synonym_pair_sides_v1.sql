-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_pair_sides_v1()
 RETURNS TABLE(pair_id uuid, gloss_key uuid, head_type text, head_id uuid, head_lemma text, head_sense text, target_type text, target_id uuid, target_lemma text, target_sense text, decision text, verifier_version text, reason text, head_article bigint, target_article bigint, bm_gloss_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT p.id, coalesce(c.gloss_id, c.bm_gloss_id),
         p.source_entity_type, p.source_entity_id, public.d10_synonym_entity_lemma_v1(p.source_entity_type, p.source_entity_id),
         nullif(btrim(c.naob_gloss), ''),
         p.target_entity_type, p.target_entity_id, public.d10_synonym_entity_lemma_v1(p.target_entity_type, p.target_entity_id),
         public.d10_synonym_target_sense_v1(p.verification_evidence, p.snapshot),
         p.decision, p.verifier_version, p.verification_evidence->>'reason',
         CASE WHEN coalesce(c.source_sense_anchor, '') LIKE 'sib:%'
              THEN CASE WHEN c.verification_evidence->>'source_article_id' ~ '^\\d+$' THEN (c.verification_evidence->>'source_article_id')::bigint END
              ELSE (SELECT g.article_id FROM public.synonym_bm_gloss_v1 g WHERE g.id = c.bm_gloss_id) END,
         CASE WHEN p.snapshot->'target'->>'article_id' ~ '^\\d+$' THEN (p.snapshot->'target'->>'article_id')::bigint END,
         c.bm_gloss_id
  FROM public.synonym_pair_v1 p
  JOIN public.synonym_candidate_queue c ON c.id = p.candidate_id
  WHERE p.status = 'done' AND p.decision IN ('verified_synonym', 'contextual_synonym');
$function$
