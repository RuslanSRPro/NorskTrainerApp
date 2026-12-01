-- Correction of the first patch transport: normalize CRLF inside anchors and fail on unmatched anchors.
SET lock_timeout='5s'; SET statement_timeout='30s';
DO $restore$ DECLARE signature text; expected text; d text; original text;
BEGIN
 FOR signature,expected IN SELECT * FROM (VALUES
   ('promote_verification_results_for_job(uuid,integer)','9d5371489823ad66d4ee49df352fbaba'),
   ('get_job_problem_items_v1(uuid)','c753413e8a1be002794e38190bfc1448')) x(signature,expected)
 LOOP
  d:=replace(pg_get_functiondef(('public.'||signature)::regprocedure),chr(13),'');
  IF position('C-1201-02' in d)>0 AND
    ((signature LIKE 'promote%' AND position('select unnest(coalesce(v_item_ids' in d)>0)
      OR (signature LIKE 'get_job%' AND position('CREATE TEMP TABLE IF NOT EXISTS d10_jp_missing_examples' in d)>0)) THEN CONTINUE; END IF;
  IF md5(d)<>expected THEN RAISE EXCEPTION 'C1201_CORRECTION_SCOPE_CHANGED: %',signature; END IF;
  SELECT payload->>'definition' INTO STRICT original FROM private.d10_c1201_card_report_backup_v1 WHERE key='function:'||signature;
  EXECUTE original;
 END LOOP;
END $restore$;
SET lock_timeout='5s';
SET statement_timeout='30s';
CREATE TABLE IF NOT EXISTS private.d10_c1201_card_report_backup_v1 (
  key text PRIMARY KEY, payload jsonb NOT NULL, saved_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.d10_c1201_card_report_backup_v1 FROM PUBLIC,anon,authenticated;

-- C-1201-02: create/reuse an expression card only AFTER the existing admission policy.
-- The current page is explicit; stage-2 membership and root expansion are untouched.
CREATE OR REPLACE FUNCTION public.d10_publish_job_expression_cards_v1(p_job_id uuid,p_item_ids uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private AS $fn$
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
    -- Reuse the existing identity/duplicate mechanism, never match by source or create a second conveyor.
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
      AND public.d10_expression_lemma_identity_v1(l.lemma)=public.d10_expression_lemma_identity_v1(r.lemma)) THEN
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
END $fn$;
REVOKE ALL ON FUNCTION public.d10_publish_job_expression_cards_v1(uuid,uuid[]) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_job_expression_cards_v1(uuid,uuid[]) TO service_role;
DO $patch$ DECLARE d text; BEGIN
 d:=replace(pg_get_functiondef('public.promote_verification_results_for_job(uuid,integer)'::regprocedure),chr(13),'');
 IF position('C-1201-02' in d)>0 THEN RETURN; END IF;
 IF md5(d)<>'c0d19c8a10414d2d770015cc35fc78ac' THEN RAISE EXCEPTION 'C1201_FUNCTION_CHANGED: promote_verification_results_for_job(uuid,integer)'; END IF;
 INSERT INTO private.d10_c1201_card_report_backup_v1(key,payload) VALUES('function:promote_verification_results_for_job(uuid,integer)',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
 IF position(replace($old$  v_count integer := 0;$old$,chr(13),'') in d)=0 THEN RAISE EXCEPTION 'C1201_PATCH_ANCHOR_MISSING'; END IF;
 d:=replace(d,replace($old$  v_count integer := 0;$old$,chr(13),''),replace($new$  v_count integer := 0;
  v_item_ids uuid[];$new$,chr(13),''));
 IF position(replace($old$begin
  with selected_items as materialized (
    select i.id
    from public.lexeme_processing_items i
    where i.job_id = p_job_id
      and i.current_stage = 'source_checks'
    order by i.id
    limit greatest(1, least(coalesce(p_limit, 10), 50))
  ),$old$,chr(13),'') in d)=0 THEN RAISE EXCEPTION 'C1201_PATCH_ANCHOR_MISSING'; END IF;
 d:=replace(d,replace($old$begin
  with selected_items as materialized (
    select i.id
    from public.lexeme_processing_items i
    where i.job_id = p_job_id
      and i.current_stage = 'source_checks'
    order by i.id
    limit greatest(1, least(coalesce(p_limit, 10), 50))
  ),$old$,chr(13),''),replace($new$begin
  -- C-1201-02: keep the exact promoted page for publication after the data-changing CTE finishes.
  SELECT array_agg(page.id) INTO v_item_ids FROM (
    SELECT i.id FROM public.lexeme_processing_items i
    WHERE i.job_id=p_job_id AND i.current_stage='source_checks'
    ORDER BY i.id LIMIT greatest(1,least(coalesce(p_limit,10),50))
  ) page;
  with selected_items as materialized (
    select unnest(coalesce(v_item_ids,'{}'::uuid[])) as id
  ),$new$,chr(13),''));
 IF position(replace($old$  return v_count;$old$,chr(13),'') in d)=0 THEN RAISE EXCEPTION 'C1201_PATCH_ANCHOR_MISSING'; END IF;
 d:=replace(d,replace($old$  return v_count;$old$,chr(13),''),replace($new$  PERFORM public.d10_publish_job_expression_cards_v1(p_job_id,coalesce(v_item_ids,'{}'::uuid[]));
  return v_count;$new$,chr(13),''));
 EXECUTE d;
END $patch$;
DO $patch$ DECLARE d text; BEGIN
 d:=replace(pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure),chr(13),'');
 IF position('C-1201-02' in d)>0 THEN RETURN; END IF;
 IF md5(d)<>'d0d144ce5e566dccdbaed82a89c41c49' THEN RAISE EXCEPTION 'C1201_FUNCTION_CHANGED: get_job_problem_items_v1(uuid)'; END IF;
 INSERT INTO private.d10_c1201_card_report_backup_v1(key,payload) VALUES('function:get_job_problem_items_v1(uuid)',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
 IF position(replace($old$    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (c.id, r.reason)$old$,chr(13),'') in d)=0 THEN RAISE EXCEPTION 'C1201_PATCH_ANCHOR_MISSING'; END IF;
 d:=replace(d,replace($old$    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (c.id, r.reason)$old$,chr(13),''),replace($new$    -- C-1201-02: all eligible NB examples, not only the chosen primary example.
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_missing_examples(lexeme_id uuid,id uuid,example_text text,source text,sense_class text) ON COMMIT DROP;
    TRUNCATE d10_jp_missing_examples;
    FOR v_i IN 0 .. (cardinality(v_ids)-1)/50 LOOP
      v_page:=v_ids[v_i*50+1:v_i*50+50];
      INSERT INTO d10_jp_missing_examples
      SELECT x.lexeme_id,x.id,x.example_text,x.source,x.sense_class
      FROM private.d10_card_example_candidates_v1(v_page) x
      WHERE x.display_priority IS NOT NULL AND NOT x.translated;
    END LOOP;
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (c.id, r.reason)$new$,chr(13),''));
 IF position(replace($old$      UNION ALL SELECT 'example_no_translation' WHERE EXISTS (
        SELECT 1 FROM (SELECT DISTINCT ON (x.lexeme_id) x.* FROM d10_jp_ex x WHERE x.lexeme_id = c.id ORDER BY x.lexeme_id, x.n) f
        WHERE nullif(btrim(f.example_text), '') IS NOT NULL AND nullif(btrim(f.translation_uk), '') IS NULL)$old$,chr(13),'') in d)=0 THEN RAISE EXCEPTION 'C1201_PATCH_ANCHOR_MISSING'; END IF;
 d:=replace(d,replace($old$      UNION ALL SELECT 'example_no_translation' WHERE EXISTS (
        SELECT 1 FROM (SELECT DISTINCT ON (x.lexeme_id) x.* FROM d10_jp_ex x WHERE x.lexeme_id = c.id ORDER BY x.lexeme_id, x.n) f
        WHERE nullif(btrim(f.example_text), '') IS NOT NULL AND nullif(btrim(f.translation_uk), '') IS NULL)$old$,chr(13),''),replace($new$      UNION ALL SELECT 'example_no_translation' WHERE EXISTS (
        SELECT 1 FROM d10_jp_missing_examples x WHERE x.lexeme_id=c.id)$new$,chr(13),''));
 IF position(replace($old$  -- C-1114-09: synonyms of stage 2$old$,chr(13),'') in d)=0 THEN RAISE EXCEPTION 'C1201_PATCH_ANCHOR_MISSING'; END IF;
 d:=replace(d,replace($old$  -- C-1114-09: synonyms of stage 2$old$,chr(13),''),replace($new$  -- C-1201-02: promoted is not the same as published; never hide a missing expression card.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,'expression','expression_card_unpublished',
    'Confirmed expression has no active linked card',it.card
  FROM d10_jp_items it LEFT JOIN public.lexemes l ON l.id=it.card
  WHERE it.kind='expression' AND it.summary->>'promotion_status'='expression_promoted'
    AND (l.id IS NULL OR l.pos<>'expression' OR NOT l.is_learning_lexeme OR coalesce(l.dictionary_status,'active')<>'active');
  IF to_regclass('pg_temp.d10_jp_missing_examples') IS NOT NULL THEN
    UPDATE d10_jp_out o SET detail=jsonb_build_object('missing_count',x.n,'examples',x.examples)::text
    FROM (SELECT m.lexeme_id,count(*) n,jsonb_agg(jsonb_build_object('id',m.id,'example_nb',m.example_text,'source',m.source,'sense_class',m.sense_class) ORDER BY m.id) examples
      FROM d10_jp_missing_examples m GROUP BY m.lexeme_id) x
    WHERE o.reason='example_no_translation' AND o.lexeme_id=x.lexeme_id;
  END IF;

  -- C-1114-09: synonyms of stage 2$new$,chr(13),''));
 EXECUTE d;
END $patch$;
