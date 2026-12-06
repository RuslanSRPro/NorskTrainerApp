-- live definition (pg_get_functiondef), overloads: 1

-- args: p_type text, p_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_entity_status_v1(p_type text, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE s private.synonym_collection_state_v1%rowtype; n integer; unfinished integer; errors integer; deferred integer; positive integer; status text;
BEGIN
 SELECT * INTO s FROM private.synonym_collection_state_v1 WHERE entity_type=p_type AND entity_id=p_id;
 SELECT count(*),count(*) FILTER(WHERE c.dispatch_status='deferred_depth'),
 count(*) FILTER(WHERE c.stage1_status IN ('failed','needs_manual_review')
  OR (c.dispatch_status IN ('skipped_ready','enrichment_done','not_dispatchable') AND c.stage1_status<>'rejected'
    AND NOT EXISTS(SELECT 1 FROM public.synonym_pair_v1 p WHERE p.candidate_id=c.id AND p.status<>'superseded'))
  OR EXISTS(SELECT 1 FROM public.synonym_pair_v1 p WHERE p.candidate_id=c.id
   AND (p.status IN ('failed','needs_manual_review') OR p.decision='needs_manual_review' OR (p.status='done' AND p.decision='verified_synonym'
 AND p.verification_evidence->>'publication_ready' IS DISTINCT FROM 'true')))
  OR EXISTS(SELECT 1 FROM private.synonym_refresh_queue_v1 q WHERE q.candidate_id=c.id AND q.status='failed')),
 count(*) FILTER(WHERE c.dispatch_status IN ('pending','awaiting_parent','in_child_job')
  OR EXISTS(SELECT 1 FROM public.synonym_pair_v1 p WHERE p.candidate_id=c.id
    AND p.status IN ('queued','processing','retry_wait','waiting_article_cache'))
  OR EXISTS(SELECT 1 FROM private.synonym_refresh_queue_v1 q WHERE q.candidate_id=c.id AND q.status='pending')),
 count(*) FILTER(WHERE EXISTS(SELECT 1 FROM public.synonym_pair_v1 p WHERE p.candidate_id=c.id
    AND p.status='done' AND p.decision='verified_synonym' AND p.published))
 INTO n,deferred,errors,unfinished,positive
 FROM public.synonym_candidate_queue c WHERE c.source_active AND c.source_entity_type=p_type AND c.source_entity_id=p_id;
 status:=CASE WHEN s.status='error' OR errors>0 THEN 'error'
   WHEN s.status='waiting' OR unfinished>0 THEN 'waiting'
   WHEN deferred>0 THEN 'deferred'
   WHEN s.entity_id IS NULL THEN 'not_checked'
   WHEN n=0 AND s.status='complete' THEN 'no_candidates'
   WHEN positive>0 THEN 'verified'
   WHEN s.status='complete' THEN 'no_verified_synonyms' ELSE s.status END;
 RETURN jsonb_build_object('status',status,'checked_at',s.checked_at,'collection_status',s.status,'reason',s.reason,
  'candidates',n,'deferred',deferred,'waiting',unfinished,'errors',errors,'verified_candidates',positive,
  'last_verified_at',(SELECT max(p.verified_at) FROM public.synonym_pair_v1 p WHERE p.source_entity_type=p_type AND p.source_entity_id=p_id));
END $function$
