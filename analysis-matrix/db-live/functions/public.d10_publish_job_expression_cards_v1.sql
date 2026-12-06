-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_item_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_publish_job_expression_cards_v1(p_job_id uuid, p_item_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE r record; v_card uuid; v_existing uuid; v_published integer:=0; v_cards jsonb:='[]'; v_missing jsonb:='[]';
BEGIN
  IF session_user NOT IN ('postgres','supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'INTERNAL_SERVICE_AUTH_REQUIRED';
  END IF;
  IF p_item_ids IS NULL OR cardinality(p_item_ids)>200 OR array_position(p_item_ids,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'EXPRESSION_PUBLICATION_EXPLICIT_PAGE_REQUIRED';
  END IF;
  IF EXISTS(SELECT 1 FROM unnest(p_item_ids) x(id) LEFT JOIN public.lexeme_processing_items i ON i.id=x.id
    WHERE i.id IS NULL OR i.job_id IS DISTINCT FROM p_job_id) THEN
    RAISE EXCEPTION 'EXPRESSION_PUBLICATION_FOREIGN_ITEM';
  END IF;
  FOR r IN SELECT DISTINCT e.id,e.lemma FROM public.lexeme_processing_items i
    JOIN public.expression_catalog e ON e.id=i.expression_id
    WHERE i.job_id=p_job_id AND i.id=ANY(p_item_ids) AND i.current_stage<>'admission_gate'
      AND i.result_summary->>'promotion_status'='expression_promoted'
    ORDER BY e.id
  LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended('expression-publication:'||r.id::text,0));
    SELECT e.lexeme_id INTO v_existing FROM public.expression_catalog e WHERE e.id=r.id FOR UPDATE;
    -- C-1202-01-v2: reuse canonical card only with a current proof and confirmed hidden link.
    IF v_existing IS NULL THEN
      IF NOT EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.id=r.id AND e.verification_status IN
        ('multi_source','usage_verified','authoritative','verified','source_verified','multi_source_verified')) THEN
        v_missing:=v_missing||jsonb_build_array(r.id); CONTINUE;
      END IF;
      v_card:=public.sync_expression_to_lexemes(r.id);
      v_published:=v_published+1;
    ELSE
      v_card:=public.d10_server_canonical_card_id_v1(v_existing);
    END IF;
    IF NOT EXISTS(SELECT 1 FROM public.lexemes l WHERE l.id=v_card AND l.pos='expression'
      AND coalesce(l.dictionary_status,'active')='active' AND l.is_learning_lexeme
      AND (public.d10_expression_lemma_identity_v1(l.lemma)=public.d10_expression_lemma_identity_v1(r.lemma)
        OR EXISTS (SELECT 1 FROM private.d10_lexeme_merge_links_v1 ml
          JOIN public.lexemes alias ON alias.id=ml.hidden_lexeme_id
          WHERE ml.visible_lexeme_id=v_card AND ml.state='hidden'
            AND ml.reason='confirmed_unit_duplicate'
            AND public.d10_expression_lemma_identity_v1(alias.lemma)=public.d10_expression_lemma_identity_v1(r.lemma)
            AND coalesce((private.d10_card_identity_proof_v1(alias.id,v_card)->>'ok')::boolean,false)))) THEN
      v_missing:=v_missing||jsonb_build_array(r.id); CONTINUE;
    END IF;
    UPDATE public.expression_catalog SET lexeme_id=v_card WHERE id=r.id AND lexeme_id IS DISTINCT FROM v_card;
    UPDATE public.lexeme_processing_items i SET lexeme_id=v_card,
      result_summary=coalesce(i.result_summary,'{}')||jsonb_build_object('card_lexeme_id',v_card,'expression_card_publication','C-1201-02'),
      updated_at=now()
      WHERE i.job_id=p_job_id AND i.id=ANY(p_item_ids) AND i.expression_id=r.id
        AND (i.lexeme_id IS DISTINCT FROM v_card OR i.result_summary->>'card_lexeme_id' IS DISTINCT FROM v_card::text);
    v_cards:=v_cards||jsonb_build_array(jsonb_build_object('expression_id',r.id,'lexeme_id',v_card));
  END LOOP;
  RETURN jsonb_build_object('ok',true,'published_count',v_published,'cards',v_cards,'unpublished_expression_ids',v_missing);
END $function$
