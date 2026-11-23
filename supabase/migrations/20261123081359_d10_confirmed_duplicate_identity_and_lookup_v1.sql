-- Confirmed same-unit aliases only; source homograph lifecycle is unchanged.
SET lock_timeout='5s'; SET statement_timeout='20s';
CREATE TABLE IF NOT EXISTS private.d10_duplicate_policy_backup_v1(
 key text PRIMARY KEY,payload jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE private.d10_duplicate_policy_backup_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_duplicate_policy_backup_v1 FROM PUBLIC,anon,authenticated;
CREATE UNIQUE INDEX IF NOT EXISTS d10_confirmed_duplicate_one_target_v1
 ON private.d10_lexeme_merge_links_v1(hidden_lexeme_id)
 WHERE state='hidden' AND reason='confirmed_unit_duplicate';

CREATE OR REPLACE FUNCTION private.d10_canonical_card_id_v1(p_id uuid)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,private AS $f$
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
END $f$;
REVOKE ALL ON FUNCTION private.d10_canonical_card_id_v1(uuid) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.d10_confirmed_duplicate_link_guard_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private AS $f$
BEGIN
 IF NEW.reason='confirmed_unit_duplicate' AND NEW.state='hidden' THEN
  NEW.visible_lexeme_id:=private.d10_canonical_card_id_v1(NEW.visible_lexeme_id);
  IF NEW.visible_lexeme_id=NEW.hidden_lexeme_id THEN RAISE EXCEPTION 'DUPLICATE_IDENTITY_CYCLE'; END IF;
 END IF;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION private.d10_confirmed_duplicate_link_guard_v1() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS d10_confirmed_duplicate_link_guard_v1 ON private.d10_lexeme_merge_links_v1;
CREATE TRIGGER d10_confirmed_duplicate_link_guard_v1 BEFORE INSERT OR UPDATE ON private.d10_lexeme_merge_links_v1
 FOR EACH ROW EXECUTE FUNCTION private.d10_confirmed_duplicate_link_guard_v1();

CREATE OR REPLACE FUNCTION public.d10_hide_confirmed_duplicate_v1(p_alias uuid,p_canonical uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private AS $f$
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
END $f$;
REVOKE ALL ON FUNCTION public.d10_hide_confirmed_duplicate_v1(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_hide_confirmed_duplicate_v1(uuid,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.d10_resolve_card_ids_v1(p_ids uuid[])
RETURNS TABLE(requested_id uuid,canonical_id uuid) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,private AS $f$
BEGIN
 IF cardinality(p_ids)>200 OR array_position(p_ids,NULL) IS NOT NULL THEN RAISE EXCEPTION 'EXPLICIT_CARD_IDS_REQUIRED'; END IF;
 RETURN QUERY SELECT i,private.d10_canonical_card_id_v1(i) FROM unnest(p_ids) i;
END $f$;
REVOKE ALL ON FUNCTION public.d10_resolve_card_ids_v1(uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.d10_resolve_card_ids_v1(uuid[]) TO authenticated,service_role;

CREATE OR REPLACE FUNCTION public.d10_lookup_expression_lexeme_v1(p_key text)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,private AS $f$
DECLARE ids uuid[]; v uuid;
BEGIN
 IF p_key IS NULL OR length(p_key)>500 THEN RETURN NULL; END IF;
 SELECT array_agg(DISTINCT private.d10_canonical_card_id_v1(e.lexeme_id)) INTO ids FROM public.expression_catalog e
  WHERE e.normalized_key=public.d10_expression_lemma_identity_v1(p_key) AND e.lexeme_id IS NOT NULL;
 IF cardinality(ids)<>1 THEN RETURN NULL; END IF;
 SELECT l.id INTO v FROM public.lexemes l WHERE l.id=ids[1] AND l.pos='expression'
  AND l.is_learning_lexeme AND coalesce(l.dictionary_status,'active')='active';
 RETURN v;
END $f$;
REVOKE ALL ON FUNCTION public.d10_lookup_expression_lexeme_v1(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.d10_lookup_expression_lexeme_v1(text) TO authenticated,service_role;

CREATE OR REPLACE FUNCTION private.d10_duplicate_write_guard_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private AS $f$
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
END $f$;
REVOKE ALL ON FUNCTION private.d10_duplicate_write_guard_v1() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS d10_00_duplicate_write_guard_v1 ON public.lexemes;
CREATE TRIGGER d10_00_duplicate_write_guard_v1 BEFORE INSERT OR UPDATE ON public.lexemes FOR EACH ROW EXECUTE FUNCTION private.d10_duplicate_write_guard_v1();

GRANT EXECUTE ON FUNCTION private.d10_canonical_card_id_v1(uuid) TO service_role;
DO $guard$ DECLARE d text; BEGIN SELECT replace(pg_get_functiondef(p.oid),chr(13),'') INTO STRICT d FROM pg_proc p WHERE p.pronamespace='private'::regnamespace AND p.proname='d10_expression_lemma_identity_trg_v1'; IF d=replace($new$CREATE OR REPLACE FUNCTION private.d10_expression_lemma_identity_trg_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private AS $function$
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
$new$,chr(13),'') THEN RETURN; END IF; IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION private.d10_expression_lemma_identity_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
 IF NEW.pos='expression' AND coalesce(NEW.homograph_key,'')='' THEN
   NEW.display_form:=coalesce(nullif(NEW.display_form,''),NEW.lemma);
   NEW.lemma:=public.d10_expression_lemma_identity_v1(NEW.lemma);
 END IF;
 RETURN NEW;
END $function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112321_FUNCTION_CHANGED: d10_expression_lemma_identity_trg_v1'; END IF; INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload) VALUES('function:private.d10_expression_lemma_identity_trg_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING; EXECUTE $new$CREATE OR REPLACE FUNCTION private.d10_expression_lemma_identity_trg_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private AS $function$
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
$new$; END $guard$;
DO $guard$ DECLARE d text; BEGIN SELECT replace(pg_get_functiondef(p.oid),chr(13),'') INTO STRICT d FROM pg_proc p WHERE p.pronamespace='private'::regnamespace AND p.proname='d10_expression_alias_candidates_trg_v1'; IF d=replace($new$CREATE OR REPLACE FUNCTION private.d10_expression_alias_candidates_trg_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private AS $function$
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
$new$,chr(13),'') THEN RETURN; END IF; IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION private.d10_expression_alias_candidates_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 IF NEW.pos='expression' AND coalesce(NEW.homograph_key,'')='' THEN
   INSERT INTO private.d10_expression_alias_candidates_v1(alias_lexeme_id,canonical_lexeme_id,identity_key,reason,evidence)
   SELECT l.id,NEW.id,public.d10_expression_lemma_identity_v1(NEW.lemma),'optional_initial_infinitive_marker',
     jsonb_build_object('scope','expression_identity','automatic_delete',false,'source_independent',true)
   FROM public.lexemes l WHERE l.pos='expression' AND l.homograph_key='' AND l.id<>NEW.id
     AND public.d10_expression_lemma_identity_v1(l.lemma)=NEW.lemma
   ON CONFLICT(alias_lexeme_id) DO UPDATE SET last_seen_at=now(),evidence=excluded.evidence;
 END IF;
 RETURN NEW;
END $function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112321_FUNCTION_CHANGED: d10_expression_alias_candidates_trg_v1'; END IF; INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload) VALUES('function:private.d10_expression_alias_candidates_trg_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING; EXECUTE $new$CREATE OR REPLACE FUNCTION private.d10_expression_alias_candidates_trg_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private AS $function$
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
$new$; END $guard$;
DO $guard$ DECLARE d text; BEGIN SELECT replace(pg_get_functiondef(p.oid),chr(13),'') INTO STRICT d FROM pg_proc p WHERE p.pronamespace='public'::regnamespace AND p.proname='sync_expression_to_lexemes'; IF d=replace($new$CREATE OR REPLACE FUNCTION public.sync_expression_to_lexemes(expr_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
DECLARE
  e expression_catalog%rowtype;
  new_lexeme_id uuid;
  v_verification verification_status;
  v_subtype expression_subtype;
  v_identity text;
BEGIN
  SELECT * INTO e FROM expression_catalog WHERE id = expr_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expression not found: %', expr_id; END IF;

  -- Identity comes from the whole expression, independently of its dictionary source.
  v_identity := public.d10_expression_lemma_identity_v1(e.lemma);
  IF v_identity = '' THEN RAISE EXCEPTION 'EXPRESSION_IDENTITY_EMPTY'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('expression-lexeme:' || v_identity, 0));
  SELECT l.id INTO new_lexeme_id FROM public.lexemes l
  WHERE l.pos = 'expression' AND coalesce(l.homograph_key,'') = ''
    AND public.d10_expression_lemma_identity_v1(l.lemma) = v_identity
  AND private.d10_canonical_card_id_v1(l.id)=l.id
  ORDER BY (l.id = private.d10_canonical_card_id_v1(e.lexeme_id)) DESC, (coalesce(l.dictionary_status,'active')='active') DESC, l.created_at, l.id
  LIMIT 1;
  IF new_lexeme_id IS NOT NULL THEN
    -- Rename a sole legacy spelling in place: its progress and identity stay intact.
    UPDATE public.lexemes SET lemma = v_identity WHERE id = new_lexeme_id;
  END IF;

  v_verification := CASE
    WHEN e.verification IN ('verified_authoritative','verified_multi_source','verified_dictionary','verified_manual','manual_approved')
      THEN 'verified_dictionary'::verification_status
    ELSE 'ai_candidate'::verification_status
  END;

  BEGIN
    v_subtype := COALESCE(e.expression_subtype, 'fixed_expression')::expression_subtype;
  EXCEPTION WHEN invalid_text_representation THEN
    v_subtype := 'fixed_expression'::expression_subtype;
  END;

  INSERT INTO lexemes (
    lemma, pos, display_form,
    translation_ua, translation_en, example, notes,
    cefr, frequency_rank, frequency_level, frequency_source,
    source, verification, status, enrichment_status
  )
  VALUES (
    v_identity, 'expression', coalesce(nullif(e.display_form,''),e.lemma),
    e.translation_ua, e.translation_en, e.example, e.notes_ua,
    e.cefr::cefr_level,
    e.frequency_rank, e.frequency_level, 'expression_catalog',
    CASE
      WHEN e.source_naob       THEN 'NAOB'
      WHEN e.source_wiktionary THEN 'Wiktionary'
      WHEN e.source_gemini     THEN 'Gemini bulk'
      ELSE 'expression_catalog'
    END,
    v_verification,
    'New'::record_status,
    'ai_candidate'
  )
  ON CONFLICT (lemma, pos, homograph_key) DO UPDATE SET
    translation_ua  = COALESCE(NULLIF(lexemes.translation_ua,''), EXCLUDED.translation_ua),
    translation_en  = COALESCE(NULLIF(lexemes.translation_en,''), EXCLUDED.translation_en),
    example         = COALESCE(NULLIF(lexemes.example,''),         EXCLUDED.example),
    cefr            = COALESCE(lexemes.cefr,            EXCLUDED.cefr),
    frequency_level = COALESCE(lexemes.frequency_level, EXCLUDED.frequency_level),
    verification    = EXCLUDED.verification
  RETURNING id INTO new_lexeme_id;

  INSERT INTO expression_data (lexeme_id, expression_subtype)
  VALUES (new_lexeme_id, v_subtype)
  ON CONFLICT (lexeme_id) DO UPDATE SET
    expression_subtype = EXCLUDED.expression_subtype;

  UPDATE expression_catalog
  SET lexeme_id = new_lexeme_id, updated_at = now()
  WHERE id = expr_id;

  RETURN new_lexeme_id;
END;
$function$
$new$,chr(13),'') THEN RETURN; END IF; IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.sync_expression_to_lexemes(expr_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
DECLARE
  e expression_catalog%rowtype;
  new_lexeme_id uuid;
  v_verification verification_status;
  v_subtype expression_subtype;
  v_identity text;
BEGIN
  SELECT * INTO e FROM expression_catalog WHERE id = expr_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expression not found: %', expr_id; END IF;

  -- Identity comes from the whole expression, independently of its dictionary source.
  v_identity := public.d10_expression_lemma_identity_v1(e.lemma);
  IF v_identity = '' THEN RAISE EXCEPTION 'EXPRESSION_IDENTITY_EMPTY'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('expression-lexeme:' || v_identity, 0));
  SELECT l.id INTO new_lexeme_id FROM public.lexemes l
  WHERE l.pos = 'expression' AND coalesce(l.homograph_key,'') = ''
    AND public.d10_expression_lemma_identity_v1(l.lemma) = v_identity
  ORDER BY (l.lemma = v_identity) DESC, (l.id = e.lexeme_id) DESC, l.created_at, l.id
  LIMIT 1;
  IF new_lexeme_id IS NOT NULL THEN
    -- Rename a sole legacy spelling in place: its progress and identity stay intact.
    UPDATE public.lexemes SET lemma = v_identity WHERE id = new_lexeme_id;
  END IF;

  v_verification := CASE
    WHEN e.verification IN ('verified_authoritative','verified_multi_source','verified_dictionary','verified_manual','manual_approved')
      THEN 'verified_dictionary'::verification_status
    ELSE 'ai_candidate'::verification_status
  END;

  BEGIN
    v_subtype := COALESCE(e.expression_subtype, 'fixed_expression')::expression_subtype;
  EXCEPTION WHEN invalid_text_representation THEN
    v_subtype := 'fixed_expression'::expression_subtype;
  END;

  INSERT INTO lexemes (
    lemma, pos, display_form,
    translation_ua, translation_en, example, notes,
    cefr, frequency_rank, frequency_level, frequency_source,
    source, verification, status, enrichment_status
  )
  VALUES (
    v_identity, 'expression', coalesce(nullif(e.display_form,''),e.lemma),
    e.translation_ua, e.translation_en, e.example, e.notes_ua,
    e.cefr::cefr_level,
    e.frequency_rank, e.frequency_level, 'expression_catalog',
    CASE
      WHEN e.source_naob       THEN 'NAOB'
      WHEN e.source_wiktionary THEN 'Wiktionary'
      WHEN e.source_gemini     THEN 'Gemini bulk'
      ELSE 'expression_catalog'
    END,
    v_verification,
    'New'::record_status,
    'ai_candidate'
  )
  ON CONFLICT (lemma, pos, homograph_key) DO UPDATE SET
    translation_ua  = COALESCE(NULLIF(lexemes.translation_ua,''), EXCLUDED.translation_ua),
    translation_en  = COALESCE(NULLIF(lexemes.translation_en,''), EXCLUDED.translation_en),
    example         = COALESCE(NULLIF(lexemes.example,''),         EXCLUDED.example),
    cefr            = COALESCE(lexemes.cefr,            EXCLUDED.cefr),
    frequency_level = COALESCE(lexemes.frequency_level, EXCLUDED.frequency_level),
    verification    = EXCLUDED.verification
  RETURNING id INTO new_lexeme_id;

  INSERT INTO expression_data (lexeme_id, expression_subtype)
  VALUES (new_lexeme_id, v_subtype)
  ON CONFLICT (lexeme_id) DO UPDATE SET
    expression_subtype = EXCLUDED.expression_subtype;

  UPDATE expression_catalog
  SET lexeme_id = new_lexeme_id, updated_at = now()
  WHERE id = expr_id;

  RETURN new_lexeme_id;
END;
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112321_FUNCTION_CHANGED: sync_expression_to_lexemes'; END IF; INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload) VALUES('function:public.sync_expression_to_lexemes',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING; EXECUTE $new$CREATE OR REPLACE FUNCTION public.sync_expression_to_lexemes(expr_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
DECLARE
  e expression_catalog%rowtype;
  new_lexeme_id uuid;
  v_verification verification_status;
  v_subtype expression_subtype;
  v_identity text;
BEGIN
  SELECT * INTO e FROM expression_catalog WHERE id = expr_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expression not found: %', expr_id; END IF;

  -- Identity comes from the whole expression, independently of its dictionary source.
  v_identity := public.d10_expression_lemma_identity_v1(e.lemma);
  IF v_identity = '' THEN RAISE EXCEPTION 'EXPRESSION_IDENTITY_EMPTY'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('expression-lexeme:' || v_identity, 0));
  SELECT l.id INTO new_lexeme_id FROM public.lexemes l
  WHERE l.pos = 'expression' AND coalesce(l.homograph_key,'') = ''
    AND public.d10_expression_lemma_identity_v1(l.lemma) = v_identity
  AND private.d10_canonical_card_id_v1(l.id)=l.id
  ORDER BY (l.id = private.d10_canonical_card_id_v1(e.lexeme_id)) DESC, (coalesce(l.dictionary_status,'active')='active') DESC, l.created_at, l.id
  LIMIT 1;
  IF new_lexeme_id IS NOT NULL THEN
    -- Rename a sole legacy spelling in place: its progress and identity stay intact.
    UPDATE public.lexemes SET lemma = v_identity WHERE id = new_lexeme_id;
  END IF;

  v_verification := CASE
    WHEN e.verification IN ('verified_authoritative','verified_multi_source','verified_dictionary','verified_manual','manual_approved')
      THEN 'verified_dictionary'::verification_status
    ELSE 'ai_candidate'::verification_status
  END;

  BEGIN
    v_subtype := COALESCE(e.expression_subtype, 'fixed_expression')::expression_subtype;
  EXCEPTION WHEN invalid_text_representation THEN
    v_subtype := 'fixed_expression'::expression_subtype;
  END;

  INSERT INTO lexemes (
    lemma, pos, display_form,
    translation_ua, translation_en, example, notes,
    cefr, frequency_rank, frequency_level, frequency_source,
    source, verification, status, enrichment_status
  )
  VALUES (
    v_identity, 'expression', coalesce(nullif(e.display_form,''),e.lemma),
    e.translation_ua, e.translation_en, e.example, e.notes_ua,
    e.cefr::cefr_level,
    e.frequency_rank, e.frequency_level, 'expression_catalog',
    CASE
      WHEN e.source_naob       THEN 'NAOB'
      WHEN e.source_wiktionary THEN 'Wiktionary'
      WHEN e.source_gemini     THEN 'Gemini bulk'
      ELSE 'expression_catalog'
    END,
    v_verification,
    'New'::record_status,
    'ai_candidate'
  )
  ON CONFLICT (lemma, pos, homograph_key) DO UPDATE SET
    translation_ua  = COALESCE(NULLIF(lexemes.translation_ua,''), EXCLUDED.translation_ua),
    translation_en  = COALESCE(NULLIF(lexemes.translation_en,''), EXCLUDED.translation_en),
    example         = COALESCE(NULLIF(lexemes.example,''),         EXCLUDED.example),
    cefr            = COALESCE(lexemes.cefr,            EXCLUDED.cefr),
    frequency_level = COALESCE(lexemes.frequency_level, EXCLUDED.frequency_level),
    verification    = EXCLUDED.verification
  RETURNING id INTO new_lexeme_id;

  INSERT INTO expression_data (lexeme_id, expression_subtype)
  VALUES (new_lexeme_id, v_subtype)
  ON CONFLICT (lexeme_id) DO UPDATE SET
    expression_subtype = EXCLUDED.expression_subtype;

  UPDATE expression_catalog
  SET lexeme_id = new_lexeme_id, updated_at = now()
  WHERE id = expr_id;

  RETURN new_lexeme_id;
END;
$function$
$new$; END $guard$;

DO $hide$ DECLARE p record; result jsonb;
BEGIN
 FOR p IN SELECT l.id AS alias_id,e.lexeme_id AS canonical_id FROM public.expression_catalog e JOIN public.lexemes l
  ON public.d10_expression_lemma_identity_v1(l.lemma)=e.normalized_key
  WHERE e.normalized_key='bli kjent med' AND l.id<>e.lexeme_id AND l.pos='expression' AND coalesce(l.homograph_key,'')=''
 LOOP
  result:=public.d10_hide_confirmed_duplicate_v1(p.alias_id,p.canonical_id);
  IF result->>'ok'<>'true' THEN RAISE EXCEPTION 'CONFIRMED_PAIR_NOT_HIDDEN: %',result;END IF;
 END LOOP;
END $hide$;
