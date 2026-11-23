-- C-1121-19: optional infinitive aliases are not new expression cards.
-- R8/R9 word/article rules are not changed. Only two confirmed historical pairs are removed.
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '25s';

CREATE TABLE IF NOT EXISTS private.d10_expression_alias_backup_v1 (
 change_id text NOT NULL, relation_name text NOT NULL, row_key text NOT NULL,
 canonical_id uuid, payload jsonb NOT NULL, backed_up_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(change_id,relation_name,row_key)
);
REVOKE ALL ON private.d10_expression_alias_backup_v1 FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.d10_expression_lemma_identity_v1(p_text text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path=pg_catalog AS $key$
 SELECT lower(regexp_replace(regexp_replace(btrim(normalize(coalesce(p_text,''),NFC)),
   '^å[[:space:]]+','','i'),'[[:space:]]+',' ','g'))
$key$;

CREATE TABLE IF NOT EXISTS private.d10_expression_alias_candidates_v1 (
 alias_lexeme_id uuid PRIMARY KEY, canonical_lexeme_id uuid NOT NULL,
 identity_key text NOT NULL, reason text NOT NULL,
 state text NOT NULL DEFAULT 'pending_review', first_seen_at timestamptz NOT NULL DEFAULT now(),
 last_seen_at timestamptz NOT NULL DEFAULT now(), evidence jsonb NOT NULL DEFAULT '{}'
);
REVOKE ALL ON private.d10_expression_alias_candidates_v1 FROM PUBLIC,anon,authenticated;

-- Missing FK indexes made the guarded deletion exceed its timeout on the first, rolled-back attempt.
CREATE INDEX IF NOT EXISTS d10_enrichment_lexeme_fk_idx_v1
 ON private.d10_job_enrichment_item_state_v1(lexeme_id);
CREATE INDEX IF NOT EXISTS d10_processing_lexeme_fk_idx_v1
 ON public.lexeme_processing_items(lexeme_id);

-- Remove the confirmed historical pairs only after preserving every affected row.
DO $cleanup$
DECLARE r record; fk record; n bigint; remaining bigint; old_key text;
BEGIN
 CREATE TEMP TABLE alias_pairs ON COMMIT DROP AS
 SELECT l.id AS alias_id,e.lexeme_id AS canonical_id,e.normalized_key
 FROM public.expression_catalog e JOIN public.lexemes l
   ON public.d10_expression_lemma_identity_v1(l.lemma)=public.d10_expression_lemma_identity_v1(e.lemma)
 JOIN public.lexemes main ON main.id=e.lexeme_id AND main.pos='expression'
 WHERE e.normalized_key IN ('kjede seg','ta på seg') AND l.id<>e.lexeme_id
   AND l.pos='expression' AND coalesce(l.homograph_key,'')=''
   AND l.lemma ~* '^å[[:space:]]+' AND main.lemma=e.normalized_key;
 SELECT count(*) INTO n FROM alias_pairs;
 IF n NOT IN (0,2) THEN RAISE EXCEPTION 'ALIAS_SET_CHANGED: %',n; END IF;
 IF n=0 THEN RETURN; END IF;
 IF EXISTS(SELECT 1 FROM alias_pairs GROUP BY alias_id HAVING count(*)>1) THEN
   RAISE EXCEPTION 'ALIAS_CANONICAL_AMBIGUOUS'; END IF;
 IF EXISTS(SELECT 1 FROM public.learning_progress p JOIN alias_pairs a ON a.alias_id=p.lexeme_id
   JOIN public.learning_progress q ON q.lexeme_id=a.canonical_id AND q.user_id=p.user_id) THEN
   RAISE EXCEPTION 'ALIAS_PROGRESS_COLLISION_REQUIRES_REVIEW'; END IF;

 -- Unknown dependencies stop the transaction, rather than being silently cascaded away.
 FOR fk IN SELECT c.conrelid::regclass AS rel,a.attname AS col
   FROM pg_constraint c JOIN pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=any(c.conkey)
   WHERE c.contype='f' AND c.confrelid='public.lexemes'::regclass
 LOOP
   IF fk.rel::text||'.'||fk.col IN ('expression_data.lexeme_id','learning_progress.lexeme_id',
      'lexeme_source_checks.lexeme_id','reviews.lexeme_id','private.d10_problem_cards_cache_v1.lexeme_id') THEN CONTINUE; END IF;
   EXECUTE format('SELECT count(*) FROM %s t JOIN alias_pairs a ON a.alias_id=t.%I',fk.rel,fk.col) INTO remaining;
   IF remaining>0 THEN RAISE EXCEPTION 'ALIAS_UNEXPECTED_DEPENDENCY: %.% (%)',fk.rel,fk.col,remaining; END IF;
 END LOOP;

 INSERT INTO private.d10_expression_alias_backup_v1(change_id,relation_name,row_key,canonical_id,payload)
 SELECT 'C-1121-19','public.lexemes',l.id::text,a.canonical_id,to_jsonb(l)
 FROM public.lexemes l JOIN alias_pairs a ON a.alias_id=l.id ON CONFLICT DO NOTHING;
 FOR r IN SELECT * FROM (VALUES ('public.expression_data'),('public.learning_progress'),
   ('public.lexeme_source_checks'),('public.reviews'),('private.d10_problem_cards_cache_v1')) t(rel)
 LOOP
   EXECUTE format($b$INSERT INTO private.d10_expression_alias_backup_v1(change_id,relation_name,row_key,canonical_id,payload)
     SELECT 'C-1121-19',%L,coalesce(to_jsonb(t)->>'id',to_jsonb(t)->>'lexeme_id'),a.canonical_id,to_jsonb(t)
     FROM %s t JOIN alias_pairs a ON a.alias_id=t.lexeme_id ON CONFLICT DO NOTHING$b$,r.rel,r.rel);
 END LOOP;
 UPDATE public.learning_progress t SET lexeme_id=a.canonical_id FROM alias_pairs a WHERE t.lexeme_id=a.alias_id;
 UPDATE public.reviews t SET lexeme_id=a.canonical_id FROM alias_pairs a WHERE t.lexeme_id=a.alias_id;
 UPDATE public.lexeme_source_checks t SET lexeme_id=a.canonical_id FROM alias_pairs a WHERE t.lexeme_id=a.alias_id;
 INSERT INTO private.d10_expression_alias_candidates_v1(alias_lexeme_id,canonical_lexeme_id,identity_key,reason,state,evidence)
 SELECT alias_id,canonical_id,normalized_key,'optional_initial_infinitive_marker','removed_after_backup',
   jsonb_build_object('change_id','C-1121-19','progress_preserved',true) FROM alias_pairs
 ON CONFLICT(alias_lexeme_id) DO UPDATE SET state='removed_after_backup',last_seen_at=now();
 DELETE FROM public.lexemes l USING alias_pairs a WHERE l.id=a.alias_id;
 IF EXISTS(SELECT 1 FROM public.lexemes l JOIN alias_pairs a ON a.alias_id=l.id) THEN
   RAISE EXCEPTION 'ALIAS_DELETE_INCOMPLETE'; END IF;
END $cleanup$;

CREATE INDEX IF NOT EXISTS d10_expression_lemma_identity_idx_v1
 ON public.lexemes(public.d10_expression_lemma_identity_v1(lemma))
 WHERE pos='expression' AND homograph_key='';

CREATE OR REPLACE FUNCTION private.d10_expression_lemma_identity_trg_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $trg$
BEGIN
 IF NEW.pos='expression' AND coalesce(NEW.homograph_key,'')='' THEN
   NEW.display_form:=coalesce(nullif(NEW.display_form,''),NEW.lemma);
   NEW.lemma:=public.d10_expression_lemma_identity_v1(NEW.lemma);
 END IF;
 RETURN NEW;
END $trg$;
DROP TRIGGER IF EXISTS d10_expression_lemma_identity_v1 ON public.lexemes;
CREATE TRIGGER d10_expression_lemma_identity_v1 BEFORE INSERT OR UPDATE OF lemma,pos ON public.lexemes
FOR EACH ROW EXECUTE FUNCTION private.d10_expression_lemma_identity_trg_v1();

CREATE OR REPLACE FUNCTION private.d10_expression_alias_candidates_trg_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private AS $trg$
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
END $trg$;
REVOKE ALL ON FUNCTION private.d10_expression_alias_candidates_trg_v1() FROM PUBLIC;
DROP TRIGGER IF EXISTS d10_expression_alias_candidates_v1 ON public.lexemes;
CREATE TRIGGER d10_expression_alias_candidates_v1 AFTER INSERT OR UPDATE OF lemma,pos ON public.lexemes
FOR EACH ROW EXECUTE FUNCTION private.d10_expression_alias_candidates_trg_v1();

DO $patch$
BEGIN
  IF replace(pg_get_functiondef('public.sync_expression_to_lexemes(uuid)'::regprocedure),E'\r','') = replace($before$CREATE OR REPLACE FUNCTION public.sync_expression_to_lexemes(expr_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
DECLARE
  e expression_catalog%rowtype;
  new_lexeme_id uuid;
  v_verification verification_status;
  v_subtype expression_subtype;
BEGIN
  SELECT * INTO e FROM expression_catalog WHERE id = expr_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expression not found: %', expr_id; END IF;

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
    e.lemma, 'expression', e.display_form,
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
$before$,E'\r','') THEN
    EXECUTE $after$CREATE OR REPLACE FUNCTION public.sync_expression_to_lexemes(expr_id uuid)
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
$after$;
  ELSIF replace(pg_get_functiondef('public.sync_expression_to_lexemes(uuid)'::regprocedure),E'\r','') <> replace($after$CREATE OR REPLACE FUNCTION public.sync_expression_to_lexemes(expr_id uuid)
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
$after$,E'\r','') THEN
    RAISE EXCEPTION 'SYNC_FUNCTION_CHANGED_REVIEW_REQUIRED';
  END IF;
END $patch$;

-- Pure, non-mutating contract checks inside the migration transaction.
DO $tests$
BEGIN
 IF public.d10_expression_lemma_identity_v1('  Å ta på seg  ')<>'ta på seg'
   OR public.d10_expression_lemma_identity_v1('ta på seg')<>'ta på seg'
   OR public.d10_expression_lemma_identity_v1('et eller annet')<>'et eller annet'
   OR public.d10_expression_lemma_identity_v1('[i|bak] glass og ramme')<>'[i|bak] glass og ramme' THEN
   RAISE EXCEPTION 'EXPRESSION_IDENTITY_CONTRACT_FAILED'; END IF;
END $tests$;
