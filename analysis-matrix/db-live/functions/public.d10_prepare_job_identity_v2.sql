-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_limit integer
CREATE OR REPLACE FUNCTION public.d10_prepare_job_identity_v2(p_job_id uuid, p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE ids uuid[]; actions jsonb; old public.lexeme_processing_items%rowtype; target public.lexemes%rowtype;
 target_expression uuid; replacement uuid; added integer:=0; redirected integer:=0; remaining boolean;
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended('identity-prepare:'||p_job_id,0));
 SELECT coalesce(array_agg(DISTINCT x.id) FILTER(WHERE x.id IS NOT NULL),'{}') INTO ids FROM(
 SELECT coalesce(i.lexeme_id,e.lexeme_id) id FROM public.lexeme_processing_items i
 LEFT JOIN public.expression_catalog e ON e.id=i.expression_id
 WHERE i.job_id=p_job_id AND i.current_stage='semantic_audit'
  AND coalesce(i.result_summary->>'identity_version','')<>'C-1129-v2'
 ORDER BY i.id LIMIT least(greatest(p_limit,1),200)) x;
 SELECT coalesce(jsonb_agg(to_jsonb(a)),'[]') INTO actions FROM public.d10_card_identity_sweep_v1(ids,p_job_id,false) a;
 FOR old IN SELECT i.* FROM public.lexeme_processing_items i LEFT JOIN public.expression_catalog e ON e.id=i.expression_id
  WHERE i.job_id=p_job_id AND i.current_stage='semantic_audit' AND coalesce(i.lexeme_id,e.lexeme_id)=ANY(ids)
    AND coalesce(i.result_summary->>'identity_version','')<>'C-1129-v2' ORDER BY i.id LOOP
  SELECT l.* INTO target FROM public.lexemes l WHERE l.id=private.d10_canonical_card_id_v1(coalesce(old.lexeme_id,(SELECT lexeme_id FROM public.expression_catalog WHERE id=old.expression_id)));
  IF target.id IS NOT NULL AND target.id IS DISTINCT FROM coalesce(old.lexeme_id,(SELECT lexeme_id FROM public.expression_catalog WHERE id=old.expression_id)) THEN
   target_expression:=NULL;
   IF target.pos='expression' THEN
    SELECT e.id INTO target_expression FROM public.expression_catalog e WHERE e.lexeme_id=target.id
    ORDER BY (e.normalized_key=public.d10_expression_lemma_identity_v1(target.lemma)) DESC,e.created_at,e.id LIMIT 1;
    IF target_expression IS NULL THEN RAISE EXCEPTION 'identity main expression has no catalog';END IF;
   END IF;
   SELECT i.id INTO replacement FROM public.lexeme_processing_items i
    WHERE i.job_id=p_job_id AND i.id<>old.id AND (i.lexeme_id=target.id OR target_expression IS NOT NULL AND i.expression_id=target_expression)
    ORDER BY i.created_at,i.id LIMIT 1;
   IF replacement IS NULL THEN
    -- Recheck the same input slot, never append candidates to the fixed stage-2 composition.
    INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload)
     VALUES('identity7:item:'||old.id,jsonb_build_object('item',to_jsonb(old),'checks',
       (SELECT jsonb_agg(to_jsonb(c)) FROM public.lexeme_source_checks c WHERE c.item_id=old.id))) ON CONFLICT(key) DO NOTHING;
    UPDATE public.lexeme_processing_items SET lexeme_id=target.id,expression_id=target_expression,
      normalized_input=target.lemma,normalized_lemma=target.lemma,pos=target.pos,status='pending',current_stage='source_checks',
      attempt_count=0,next_retry_at=NULL,last_error=NULL,started_at=NULL,finished_at=NULL,
      result_summary=(old.result_summary-ARRAY['resolved_features','expression_id','verification_evidence','verification_result','card_action'])||
       jsonb_build_object('identity_previous_lexeme_id',old.lexeme_id,'identity_version','C-1129-v2',
         'resolved_lexeme_id',target.id,'resolved_lemma',target.lemma,'promotion_status','identity_recheck_required'),updated_at=clock_timestamp()
      WHERE id=old.id;
    UPDATE public.lexeme_source_checks SET lexeme_id=target.id,query=target.lemma,
       query_type=CASE WHEN target.pos='expression' THEN 'expression' ELSE 'token' END,status='pending',quality=NULL,found=NULL,
       registered_entry=false,whole_unit_match=false,component_match=false,usage_match=false,
       attempt_count=0,next_retry_at=NULL,last_checked_at=NULL,error_code=NULL,error_message=NULL,
       previous_status=NULL,previous_quality=NULL,previous_found=NULL,verification_run_id=NULL,
       evidence='{}',urls='[]',authoritative_relations='[]',updated_at=clock_timestamp() WHERE item_id=old.id;
    IF NOT FOUND THEN RAISE EXCEPTION 'identity recheck has no source checks';END IF;
    added:=added+1;
   ELSE
    -- The existing canonical input owns processing; the excluded alias stays traceable.
    UPDATE public.lexeme_processing_items SET result_summary=result_summary||jsonb_build_object('identity_redirect_item',replacement) WHERE id=old.id;
   END IF;
   redirected:=redirected+1;
  END IF;
  UPDATE public.lexeme_processing_items SET result_summary=coalesce(result_summary,'{}')||jsonb_build_object('identity_version','C-1129-v2'),updated_at=clock_timestamp() WHERE id=old.id;
 END LOOP;
 SELECT EXISTS(SELECT 1 FROM public.lexeme_processing_items i LEFT JOIN public.expression_catalog e ON e.id=i.expression_id
  WHERE i.job_id=p_job_id AND i.current_stage='semantic_audit' AND coalesce(i.lexeme_id,e.lexeme_id) IS NOT NULL
   AND coalesce(i.result_summary->>'identity_version','')<>'C-1129-v2') INTO remaining;
 RETURN jsonb_build_object('ok',true,'cards',cardinality(ids),'actions',actions,'recheck_items_added',added,'redirected',redirected,'has_more',remaining);
END $function$
