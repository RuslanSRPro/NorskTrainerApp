-- live definition (pg_get_functiondef), overloads: 1

-- args: p_alias uuid, p_canonical uuid
CREATE OR REPLACE FUNCTION public.d10_hide_confirmed_duplicate_v1(p_alias uuid, p_canonical uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE a public.lexemes%rowtype; c public.lexemes%rowtype; v uuid; valid boolean:=false; proof text;
 key_a text; key_c text; bm_a bigint[]; bm_c bigint[]; na_a text[]; na_c text[];
BEGIN
 PERFORM pg_advisory_xact_lock(20261123,1);
 v:=private.d10_canonical_card_id_v1(p_canonical);
 IF p_alias=v THEN RETURN jsonb_build_object('ok',true,'action','already_canonical','canonical_id',v); END IF;
 IF private.d10_canonical_card_id_v1(p_alias)<>p_alias THEN
  RETURN jsonb_build_object('ok',true,'action','already_hidden','canonical_id',private.d10_canonical_card_id_v1(p_alias));
 END IF;
 PERFORM 1 FROM public.lexemes WHERE id IN(p_alias,v) ORDER BY id FOR UPDATE;
 SELECT * INTO a FROM public.lexemes WHERE id=p_alias;
 SELECT * INTO c FROM public.lexemes WHERE id=v;
 IF a.id IS NULL OR c.id IS NULL THEN RAISE EXCEPTION 'DUPLICATE_CARD_MISSING'; END IF;
 IF a.pos IS DISTINCT FROM c.pos OR coalesce(a.homograph_key,'')<>'' OR coalesce(c.homograph_key,'')<>''
  OR coalesce(c.dictionary_status,'active')<>'active' THEN
  RETURN jsonb_build_object('ok',false,'action','needs_manual_review','reason','pos_homograph_or_target_conflict');
 END IF;
 key_a:=lower(regexp_replace(btrim(normalize(a.lemma,NFC)),'[[:space:]]+',' ','g'));
 key_c:=lower(regexp_replace(btrim(normalize(c.lemma,NFC)),'[[:space:]]+',' ','g'));
 IF a.pos IN('expression','verb') THEN key_a:=public.d10_expression_lemma_identity_v1(a.lemma);key_c:=public.d10_expression_lemma_identity_v1(c.lemma);END IF;
 -- C-1203-04: hiding the form without a leading en|ei|et in favour of the form with it (base >= 2 words)
 IF a.pos='expression' AND key_a<>key_c AND key_c ~ '^(en|ei|et) ' AND regexp_replace(key_c,'^(en|ei|et) ','')=key_a
    AND key_a LIKE '% %' THEN key_a:=key_c; END IF;
 IF key_a<>key_c THEN RETURN jsonb_build_object('ok',false,'action','needs_manual_review','reason','whole_unit_identity_mismatch');END IF;
 IF a.pos='expression' THEN
  valid:=EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id=v AND (e.normalized_key=key_c
    -- C-1203-04b: the kept card's own row may store the key without the leading article
    OR (key_c ~ '^(en|ei|et) ' AND e.normalized_key=regexp_replace(key_c,'^(en|ei|et) ',''))));
  proof:='explicit_whole_expression_catalog_binding';
 ELSE
  SELECT array_agg(article_id ORDER BY article_id) INTO bm_a FROM private.authoritative_morphology_article_bindings_v2 WHERE lexeme_id=a.id AND is_active AND dictionary_code='bm' AND pos=a.pos;
  SELECT array_agg(article_id ORDER BY article_id) INTO bm_c FROM private.authoritative_morphology_article_bindings_v2 WHERE lexeme_id=c.id AND is_active AND dictionary_code='bm' AND pos=c.pos;
  SELECT array_agg(slug ORDER BY slug) INTO na_a FROM private.d10_naob_homograph_cards_v1 WHERE main_lexeme_id=a.id AND decision='main_article';
  SELECT array_agg(slug ORDER BY slug) INTO na_c FROM private.d10_naob_homograph_cards_v1 WHERE main_lexeme_id=c.id AND decision='main_article';
  IF (bm_a IS NOT NULL AND bm_c IS NOT NULL AND bm_a<>bm_c) OR (na_a IS NOT NULL AND na_c IS NOT NULL AND na_a<>na_c) THEN
   RETURN jsonb_build_object('ok',false,'action','needs_manual_review','reason','own_record_bindings_conflict');
  END IF;
  valid:=(bm_a IS NOT NULL AND bm_a=bm_c) OR (na_a IS NOT NULL AND na_a=na_c);
  proof:='same_own_bound_source_records';
  IF NOT coalesce(valid,false) THEN
   valid:=EXISTS(SELECT 1 FROM public.entity_translations x JOIN public.entity_translations y ON y.source=x.source AND y.source_entry_id=x.source_entry_id
    WHERE x.lexeme_id=a.id AND y.lexeme_id=c.id AND x.source='lexin' AND x.source_entry_id IS NOT NULL
      AND x.source_pos=a.pos AND y.source_pos=c.pos);
   proof:='same_pos_scoped_lexin_entry';
  END IF;
 END IF;
 IF NOT coalesce(valid,false) THEN
  RETURN jsonb_build_object('ok',false,'action','needs_manual_review','reason','own_record_identity_not_proven');
 END IF;
 -- Never choose a winner between two personal learning states.
 IF EXISTS(SELECT 1 FROM public.learning_progress x JOIN public.learning_progress y ON x.user_id=y.user_id
   WHERE x.lexeme_id=a.id AND y.lexeme_id=c.id) THEN
  RETURN jsonb_build_object('ok',false,'action','needs_manual_review','reason','learning_state_collision');
 END IF;
 INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload) VALUES
  ('lexeme:'||a.id,to_jsonb(a)),('canonical:'||c.id,to_jsonb(c)) ON CONFLICT DO NOTHING;
 INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload)
  SELECT 'progress:'||p.id,to_jsonb(p) FROM public.learning_progress p WHERE p.lexeme_id=a.id ON CONFLICT DO NOTHING;
 INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload)
  SELECT 'review:'||r.id,to_jsonb(r) FROM public.reviews r WHERE r.lexeme_id=a.id ON CONFLICT DO NOTHING;
 UPDATE public.learning_progress SET lexeme_id=c.id WHERE lexeme_id=a.id;
 UPDATE public.reviews SET lexeme_id=c.id WHERE lexeme_id=a.id;
 INSERT INTO private.d10_lexeme_merge_links_v1(hidden_lexeme_id,visible_lexeme_id,reason,state,previous_dictionary_status,previous_exclusion_reason,evidence)
 VALUES(a.id,c.id,'confirmed_unit_duplicate','hidden',a.dictionary_status,a.dictionary_exclusion_reason,
   jsonb_build_object('proof',proof,'identity_key',key_c,'pos',a.pos,'previous_is_learning_lexeme',a.is_learning_lexeme,'automatic_delete',false));
 -- Flatten predecessors of this confirmed alias, not R8/R9 links.
 UPDATE private.d10_lexeme_merge_links_v1 SET visible_lexeme_id=c.id
  WHERE visible_lexeme_id=a.id AND state='hidden' AND reason='confirmed_unit_duplicate';
 UPDATE public.lexemes SET dictionary_status='excluded',is_learning_lexeme=false,
  dictionary_exclusion_reason='d10_duplicate_of:'||c.id WHERE id=a.id;
 UPDATE private.d10_expression_alias_candidates_v1 SET state='confirmed_hidden',canonical_lexeme_id=c.id,last_seen_at=now()
  WHERE alias_lexeme_id=a.id;
 RETURN jsonb_build_object('ok',true,'action','hidden','canonical_id',c.id,'hidden_id',a.id,'proof',proof);
END $function$
