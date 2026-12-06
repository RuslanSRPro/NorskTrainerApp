-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_maintenance_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE r record; v jsonb; fetched integer:=0; prepared jsonb; woke boolean:=false;
BEGIN
 IF NOT coalesce((SELECT after_analysis_enabled FROM public.synonym_bm_config_v1 WHERE singleton),false) THEN
  RETURN jsonb_build_object('skipped','disabled');
 END IF;
 IF NOT pg_try_advisory_xact_lock(20261031,2) THEN RETURN jsonb_build_object('skipped','busy'); END IF;
 FOR r IN SELECT job_id FROM private.synonym_job_retry_v1
    WHERE status='pending' AND next_attempt_at<=now() ORDER BY next_attempt_at LIMIT 5 FOR UPDATE SKIP LOCKED
 LOOP
   PERFORM public.d10_synonym_after_job_v1(r.job_id);
 END LOOP;
 v:=public.d10_synonym_bm_retry_analysis_v1();
 -- Resume dispatch after a child/job daily limit or a resolver completion.
 PERFORM public.d10_synonym_dispatch_v1(NULL);
 FOR r IN SELECT DISTINCT CASE WHEN p.target_article_key ~ '^[0-9]+$' THEN p.target_article_key::bigint END article_id FROM public.synonym_pair_v1 p
  JOIN public.synonym_candidate_queue c ON c.id=p.candidate_id
  LEFT JOIN private.synonym_article_retry_v1 a ON a.article_id=CASE WHEN p.target_article_key ~ '^[0-9]+$' THEN p.target_article_key::bigint END
  WHERE p.status='waiting_article_cache' AND c.source_active AND p.target_article_key ~ '^[0-9]+$'
    AND NOT EXISTS(SELECT 1 FROM public.ordbokene_article_cache k WHERE k.article_id=CASE WHEN p.target_article_key ~ '^[0-9]+$' THEN p.target_article_key::bigint END AND lower(k.dictionary_code)='bm')
    AND coalesce(a.attempts,0)<4 AND (a.requested_at IS NULL OR a.requested_at<now()-interval '5 minutes')
  ORDER BY 1 LIMIT 10
 LOOP
  INSERT INTO private.synonym_article_retry_v1 AS a(article_id,attempts,requested_at)
   VALUES(r.article_id,1,now()) ON CONFLICT(article_id) DO UPDATE SET attempts=a.attempts+1,requested_at=now();
  IF public.d10_synonym_bm_call_edge_v1('ordbokene-article-fetcher',jsonb_build_object('article_id',r.article_id,'dictionary_code','bm'))
    THEN fetched:=fetched+1;
  ELSE UPDATE private.synonym_article_retry_v1 SET last_error='fetch_request_failed' WHERE article_id=r.article_id; END IF;
 END LOOP;
 UPDATE public.synonym_pair_v1 p SET status='needs_manual_review',rule_reason='article_fetch_exhausted',updated_at=now()
 FROM private.synonym_article_retry_v1 a
 WHERE p.status='waiting_article_cache' AND p.target_article_key=a.article_id::text AND a.attempts>=4
  AND a.requested_at<now()-interval '5 minutes'
  AND NOT EXISTS(SELECT 1 FROM public.ordbokene_article_cache k WHERE k.article_id=a.article_id AND lower(k.dictionary_code)='bm');
 FOR r IN SELECT DISTINCT c.id,c.source_job_id FROM public.synonym_candidate_queue c
  WHERE c.source_active AND c.dispatch_status IN ('skipped_ready','enrichment_done')
   AND (NOT EXISTS(SELECT 1 FROM public.synonym_pair_v1 p WHERE p.candidate_id=c.id)
       AND coalesce(c.verification_evidence->'stage_a'->>'prepared_at','')=''
     OR EXISTS(SELECT 1 FROM public.synonym_pair_v1 p JOIN public.ordbokene_article_cache k
        ON k.article_id::text=p.target_article_key AND lower(k.dictionary_code)='bm'
        WHERE p.candidate_id=c.id AND p.status='waiting_article_cache'))
   AND NOT EXISTS(SELECT 1 FROM private.synonym_refresh_queue_v1 q WHERE q.candidate_id=c.id AND q.status IN ('pending','failed'))
  ORDER BY c.id LIMIT 100
 LOOP PERFORM public.d10_synonym_enqueue_refresh_v1(r.id,r.source_job_id,'resume_ready'); END LOOP;
 prepared:=public.d10_synonym_drain_refresh_v1(50);
 IF public.d10_synonym_verifier_pending_v1()>0 THEN
  woke:=public.d10_synonym_bm_call_edge_v1('synonym-verifier',jsonb_build_object('reason','analysis_queue_tick'));
 END IF;
 RETURN jsonb_build_object('mode','analysis_only','new_words',0,'retry',v,'article_requests',fetched,'refresh',prepared,'verifier_woken',woke);
END $function$
