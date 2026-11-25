CREATE OR REPLACE FUNCTION public.d10_expression_lemma_identity_v1(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT lower(regexp_replace(regexp_replace(btrim(normalize(coalesce(p_text,''),NFC)),
   '^å[[:space:]]+','','i'),'[[:space:]]+',' ','g'))
$function$;

CREATE OR REPLACE FUNCTION private.d10_canonical_card_id_v1(p_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v uuid:=p_id; n uuid; seen uuid[]:='{}';
BEGIN
 LOOP
  IF v=ANY(seen) OR cardinality(seen)>=32 THEN RAISE EXCEPTION 'DUPLICATE_IDENTITY_CYCLE'; END IF;
  seen:=array_append(seen,v);
  SELECT k.visible_lexeme_id INTO n FROM private.d10_lexeme_merge_links_v1 k
   WHERE k.hidden_lexeme_id=v AND k.reason='confirmed_unit_duplicate' AND k.state='hidden';
  IF NOT FOUND THEN RETURN v; END IF;
  v:=n;
 END LOOP;
END $function$;

CREATE OR REPLACE FUNCTION private.d10_confirmed_duplicate_link_guard_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 IF NEW.reason='confirmed_unit_duplicate' AND NEW.state='hidden' THEN
  NEW.visible_lexeme_id:=private.d10_canonical_card_id_v1(NEW.visible_lexeme_id);
  IF NEW.visible_lexeme_id=NEW.hidden_lexeme_id THEN RAISE EXCEPTION 'DUPLICATE_IDENTITY_CYCLE'; END IF;
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION private.d10_duplicate_write_guard_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v uuid; l public.lexemes%rowtype; key text;
BEGIN
 IF TG_OP='UPDATE' THEN
  v:=private.d10_canonical_card_id_v1(OLD.id);
  IF v<>OLD.id THEN
   NEW.dictionary_status:='excluded';NEW.is_learning_lexeme:=false;
   NEW.dictionary_exclusion_reason:='d10_duplicate_of:'||v;
   NEW.lemma:=OLD.lemma;NEW.pos:=OLD.pos;NEW.homograph_key:=OLD.homograph_key;
  END IF;
  RETURN NEW;
 END IF;
 -- Writes through an already confirmed exact alias reuse its existing target key.
 SELECT k.visible_lexeme_id INTO v FROM private.d10_lexeme_merge_links_v1 k JOIN public.lexemes a ON a.id=k.hidden_lexeme_id
  WHERE k.state='hidden' AND k.reason='confirmed_unit_duplicate' AND a.lemma=NEW.lemma AND a.pos=NEW.pos
    AND coalesce(a.homograph_key,'')=coalesce(NEW.homograph_key,'') LIMIT 1;
 IF v IS NOT NULL THEN SELECT * INTO l FROM public.lexemes WHERE id=private.d10_canonical_card_id_v1(v);NEW.lemma:=l.lemma; END IF;
 IF NEW.pos='expression' AND coalesce(NEW.homograph_key,'')='' THEN
  key:=public.d10_expression_lemma_identity_v1(NEW.lemma);
  PERFORM pg_advisory_xact_lock(hashtextextended('expression-lexeme:'||key,0));
  SELECT x.* INTO l FROM public.lexemes x
  WHERE x.pos='expression' AND coalesce(x.homograph_key,'')='' AND coalesce(x.dictionary_status,'active')='active'
    AND private.d10_canonical_card_id_v1(x.id)=x.id AND public.d10_expression_lemma_identity_v1(x.lemma)=key
  ORDER BY EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.normalized_key=key AND e.lexeme_id=x.id) DESC,x.created_at,x.id LIMIT 1;
  IF FOUND THEN NEW.lemma:=l.lemma; END IF;
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION private.d10_expression_lemma_identity_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE k text; existing_lemma text;
BEGIN
 IF TG_OP='UPDATE' AND private.d10_canonical_card_id_v1(OLD.id)<>OLD.id THEN RETURN NEW; END IF;
 IF NEW.pos='expression' AND coalesce(NEW.homograph_key,'')='' THEN
  NEW.display_form:=coalesce(nullif(NEW.display_form,''),NEW.lemma);
  k:=public.d10_expression_lemma_identity_v1(NEW.lemma);
  IF TG_OP='UPDATE' AND public.d10_expression_lemma_identity_v1(OLD.lemma)=k THEN
   NEW.lemma:=OLD.lemma; -- normalization must not rename an existing stable ID
  ELSE
   SELECT l.lemma INTO existing_lemma FROM public.lexemes l WHERE l.pos='expression'
    AND coalesce(l.homograph_key,'')='' AND coalesce(l.dictionary_status,'active')='active'
    AND public.d10_expression_lemma_identity_v1(l.lemma)=k AND private.d10_canonical_card_id_v1(l.id)=l.id
   ORDER BY EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.normalized_key=k AND e.lexeme_id=l.id) DESC,l.created_at,l.id LIMIT 1;
   NEW.lemma:=coalesce(existing_lemma,k);
  END IF;
 END IF;
 RETURN NEW;
END $function$;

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
 IF key_a<>key_c THEN RETURN jsonb_build_object('ok',false,'action','needs_manual_review','reason','whole_unit_identity_mismatch');END IF;
 IF a.pos='expression' THEN
  valid:=EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id=v AND e.normalized_key=key_c);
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
END $function$;

CREATE OR REPLACE FUNCTION private.d10_expression_alias_candidates_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE k text; target uuid; r record; result jsonb;
BEGIN
 IF NEW.pos='expression' AND coalesce(NEW.homograph_key,'')='' THEN
  k:=public.d10_expression_lemma_identity_v1(NEW.lemma);
  SELECT private.d10_canonical_card_id_v1(e.lexeme_id) INTO target FROM public.expression_catalog e
   WHERE e.normalized_key=k AND e.lexeme_id IS NOT NULL LIMIT 1;
  IF target IS NULL THEN RETURN NEW; END IF;
  FOR r IN SELECT l.id FROM public.lexemes l WHERE l.pos='expression' AND coalesce(l.homograph_key,'')=''
   AND public.d10_expression_lemma_identity_v1(l.lemma)=k AND l.id<>target
   AND private.d10_canonical_card_id_v1(l.id)=l.id ORDER BY l.created_at,l.id LIMIT 20
  LOOP
   INSERT INTO private.d10_expression_alias_candidates_v1(alias_lexeme_id,canonical_lexeme_id,identity_key,reason,evidence)
    VALUES(r.id,target,k,'whole_expression_identity',jsonb_build_object('source_independent',true,'automatic_delete',false))
   ON CONFLICT(alias_lexeme_id) DO UPDATE SET canonical_lexeme_id=excluded.canonical_lexeme_id,last_seen_at=now()
    WHERE d10_expression_alias_candidates_v1.state<>'confirmed_hidden';
   result:=public.d10_hide_confirmed_duplicate_v1(r.id,target);
   IF result->>'action'='needs_manual_review' THEN
    UPDATE private.d10_expression_alias_candidates_v1 SET reason=result->>'reason',evidence=evidence||result,last_seen_at=now() WHERE alias_lexeme_id=r.id;
   END IF;
  END LOOP;
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.d10_problem_cards_refresh_job_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
 SET statement_timeout TO '20s'
AS $function$
DECLARE
  v_ids uuid[];
  v_page uuid[];
  v_i integer;
  v_n integer := 0;
  v_k integer;
BEGIN
  IF p_job_id IS NULL THEN RAISE EXCEPTION 'INVALID_JOB_ID'; END IF;
  -- same lock as private.d10_problem_cards_refresh_step_v1: never two writers of the cache at once
  IF NOT pg_try_advisory_xact_lock(hashtextextended('d10_problem_cards_refresh_v1', 1111)) THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'refresh step running, the cron step catches up');
  END IF;

  SELECT coalesce(array_agg(q.c), '{}') INTO v_ids FROM (
    SELECT DISTINCT coalesce(i.lexeme_id, e.lexeme_id) AS c
    FROM public.lexeme_processing_items i
    LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
    WHERE i.job_id = p_job_id AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL
    LIMIT 1000) q;
  IF cardinality(v_ids) = 0 THEN
    RETURN jsonb_build_object('ok', true, 'cards', 0, 'problems_written', 0);
  END IF;

  FOR v_i IN 0 .. (cardinality(v_ids) - 1) / 50 LOOP
    v_page := v_ids[v_i * 50 + 1 : v_i * 50 + 50];
    -- D10_problem_cards_write_changed_v1: write only rows that changed (was: delete + insert all)
    v_k := private.d10_problem_cards_apply_v1(v_page);
    v_n := v_n + v_k;
  END LOOP;

  RETURN jsonb_build_object('ok', true, 'cards', cardinality(v_ids), 'problems_written', v_n);
END
$function$;

CREATE TRIGGER d10_confirmed_duplicate_link_guard_v1 BEFORE INSERT OR UPDATE ON private.d10_lexeme_merge_links_v1 FOR EACH ROW EXECUTE FUNCTION private.d10_confirmed_duplicate_link_guard_v1();
CREATE TRIGGER d10_00_duplicate_write_guard_v1 BEFORE INSERT OR UPDATE ON public.lexemes FOR EACH ROW EXECUTE FUNCTION private.d10_duplicate_write_guard_v1();
CREATE TRIGGER d10_expression_alias_candidates_v1 AFTER INSERT OR UPDATE OF lemma, pos ON public.lexemes FOR EACH ROW EXECUTE FUNCTION private.d10_expression_alias_candidates_trg_v1();
CREATE TRIGGER d10_expression_lemma_identity_v1 BEFORE INSERT OR UPDATE OF lemma, pos ON public.lexemes FOR EACH ROW EXECUTE FUNCTION private.d10_expression_lemma_identity_trg_v1();
