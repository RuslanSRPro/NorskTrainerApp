SET lock_timeout='5s'; SET statement_timeout='20s';
CREATE TABLE IF NOT EXISTS private.d10_open16_backup_v1(key text PRIMARY KEY,payload jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE private.d10_open16_backup_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_open16_backup_v1 FROM PUBLIC,anon,authenticated;

DO $guard$ DECLARE d text; BEGIN
d:=replace(pg_get_functiondef('public.d10_admission_decision_v1(jsonb,text,text,text,text,text)'::regprocedure),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_admission_decision_v1(p_evidence jsonb, p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_decision jsonb := public.dictionary_admission_decision(
    p_lemma, p_surface_form, p_pos, p_match_type, p_verification_tier);
  v_pos text := lower(btrim(coalesce(p_pos, '')));
  v_ord jsonb := p_evidence -> 'Ordbokene';
  v_rule_pos text;
begin
  -- C-1122-06: a registered entry of another POS cannot authorize this card.
  -- A same-POS confirmed source can still override the other source's mismatch.
  if nullif(v_pos,'') is not null and v_pos <> 'expression'
     and exists (select 1 from jsonb_each(coalesce(p_evidence,'{}'::jsonb)) e
       where e.key in ('Ordbokene','NAOB','Lexin','Wiktionary')
         and e.value->>'found'='true' and e.value->>'registered_entry'='true'
         and e.value->'evidence'->>'pos_match'='mismatch')
     and not exists (select 1 from jsonb_each(coalesce(p_evidence,'{}'::jsonb)) e
       where e.key in ('Ordbokene','NAOB','Lexin','Wiktionary')
         and e.value->>'found'='true' and e.value->>'registered_entry'='true'
         and e.value->'evidence'->>'pos_match'='match'
         and e.value->'evidence'->>'requested_pos'=v_pos) then
    return jsonb_build_object('admit',false,'status','pos_unverified',
      'reason','CONFIRMED_ARTICLE_POS_CONFLICT');
  end if;
  if coalesce((v_decision ->> 'admit')::boolean, false)
     or v_decision ->> 'rule_type' is distinct from 'function_word' then
    return v_decision;
  end if;

  -- Only a rule written without a part of speech.
  select r.pos into v_rule_pos
  from public.dictionary_admission_rules r
  where r.id::text = v_decision ->> 'rule_id';
  if not found or v_rule_pos is not null then
    return v_decision;
  end if;

  -- Ordbøkene confirmed an own Bokmål article of this part of speech.
  if v_pos in ('noun', 'verb', 'adjective')
     and v_ord is not null
     and (v_ord ->> 'found') = 'true'
     and (v_ord ->> 'registered_entry') = 'true'
     and v_ord -> 'evidence' -> 'raw_preview' ->> 'dictionary_code' = 'bm'
     and lower(v_ord -> 'evidence' -> 'raw_preview' ->> 'pos') = v_pos
     and jsonb_typeof(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') = 'array'
     and jsonb_array_length(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') > 0 then
    return jsonb_build_object(
      'admit', true,
      'status', 'allowed',
      'reason', 'lexical_pos_ordbokene_article',
      'overridden_rule_id', v_decision ->> 'rule_id',
      'overridden_reason', v_decision ->> 'reason');
  end if;

  -- C-1117-01 (A): a function word becomes a reference card (full processing, not for learning: trigger on lexemes)
  return jsonb_build_object(
    'admit', true,
    'status', 'allowed',
    'reason', 'function_word_reference',
    'function_word_reference', true,
    'function_word_reason', v_decision ->> 'reason',
    'overridden_rule_id', v_decision ->> 'rule_id');
end;
$function$
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_admission_decision_v1(p_evidence jsonb, p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_decision jsonb := public.dictionary_admission_decision(
    p_lemma, p_surface_form, p_pos, p_match_type, p_verification_tier);
  v_pos text := lower(btrim(coalesce(p_pos, '')));
  v_ord jsonb := p_evidence -> 'Ordbokene';
  v_rule_pos text;
begin
  if coalesce((v_decision ->> 'admit')::boolean, false)
     or v_decision ->> 'rule_type' is distinct from 'function_word' then
    return v_decision;
  end if;

  -- Only a rule written without a part of speech.
  select r.pos into v_rule_pos
  from public.dictionary_admission_rules r
  where r.id::text = v_decision ->> 'rule_id';
  if not found or v_rule_pos is not null then
    return v_decision;
  end if;

  -- Ordbøkene confirmed an own Bokmål article of this part of speech.
  if v_pos in ('noun', 'verb', 'adjective')
     and v_ord is not null
     and (v_ord ->> 'found') = 'true'
     and (v_ord ->> 'registered_entry') = 'true'
     and v_ord -> 'evidence' -> 'raw_preview' ->> 'dictionary_code' = 'bm'
     and lower(v_ord -> 'evidence' -> 'raw_preview' ->> 'pos') = v_pos
     and jsonb_typeof(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') = 'array'
     and jsonb_array_length(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') > 0 then
    return jsonb_build_object(
      'admit', true,
      'status', 'allowed',
      'reason', 'lexical_pos_ordbokene_article',
      'overridden_rule_id', v_decision ->> 'rule_id',
      'overridden_reason', v_decision ->> 'reason');
  end if;

  -- C-1117-01 (A): a function word becomes a reference card (full processing, not for learning: trigger on lexemes)
  return jsonb_build_object(
    'admit', true,
    'status', 'allowed',
    'reason', 'function_word_reference',
    'function_word_reference', true,
    'function_word_reason', v_decision ->> 'reason',
    'overridden_rule_id', v_decision ->> 'rule_id');
end;
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112206_LIVE_FUNCTION_CHANGED'; END IF;
INSERT INTO private.d10_open16_backup_v1(key,payload) VALUES ('function:d10_admission_decision_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_admission_decision_v1(p_evidence jsonb, p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_decision jsonb := public.dictionary_admission_decision(
    p_lemma, p_surface_form, p_pos, p_match_type, p_verification_tier);
  v_pos text := lower(btrim(coalesce(p_pos, '')));
  v_ord jsonb := p_evidence -> 'Ordbokene';
  v_rule_pos text;
begin
  -- C-1122-06: a registered entry of another POS cannot authorize this card.
  -- A same-POS confirmed source can still override the other source's mismatch.
  if nullif(v_pos,'') is not null and v_pos <> 'expression'
     and exists (select 1 from jsonb_each(coalesce(p_evidence,'{}'::jsonb)) e
       where e.key in ('Ordbokene','NAOB','Lexin','Wiktionary')
         and e.value->>'found'='true' and e.value->>'registered_entry'='true'
         and e.value->'evidence'->>'pos_match'='mismatch')
     and not exists (select 1 from jsonb_each(coalesce(p_evidence,'{}'::jsonb)) e
       where e.key in ('Ordbokene','NAOB','Lexin','Wiktionary')
         and e.value->>'found'='true' and e.value->>'registered_entry'='true'
         and e.value->'evidence'->>'pos_match'='match'
         and e.value->'evidence'->>'requested_pos'=v_pos) then
    return jsonb_build_object('admit',false,'status','pos_unverified',
      'reason','CONFIRMED_ARTICLE_POS_CONFLICT');
  end if;
  if coalesce((v_decision ->> 'admit')::boolean, false)
     or v_decision ->> 'rule_type' is distinct from 'function_word' then
    return v_decision;
  end if;

  -- Only a rule written without a part of speech.
  select r.pos into v_rule_pos
  from public.dictionary_admission_rules r
  where r.id::text = v_decision ->> 'rule_id';
  if not found or v_rule_pos is not null then
    return v_decision;
  end if;

  -- Ordbøkene confirmed an own Bokmål article of this part of speech.
  if v_pos in ('noun', 'verb', 'adjective')
     and v_ord is not null
     and (v_ord ->> 'found') = 'true'
     and (v_ord ->> 'registered_entry') = 'true'
     and v_ord -> 'evidence' -> 'raw_preview' ->> 'dictionary_code' = 'bm'
     and lower(v_ord -> 'evidence' -> 'raw_preview' ->> 'pos') = v_pos
     and jsonb_typeof(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') = 'array'
     and jsonb_array_length(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') > 0 then
    return jsonb_build_object(
      'admit', true,
      'status', 'allowed',
      'reason', 'lexical_pos_ordbokene_article',
      'overridden_rule_id', v_decision ->> 'rule_id',
      'overridden_reason', v_decision ->> 'reason');
  end if;

  -- C-1117-01 (A): a function word becomes a reference card (full processing, not for learning: trigger on lexemes)
  return jsonb_build_object(
    'admit', true,
    'status', 'allowed',
    'reason', 'function_word_reference',
    'function_word_reference', true,
    'function_word_reason', v_decision ->> 'reason',
    'overridden_rule_id', v_decision ->> 'rule_id');
end;
$function$
$new$; END $guard$;


DO $guard$ DECLARE d text; BEGIN
d:=replace(pg_get_functiondef('public.d10_homograph_candidates_for_job_v1(uuid,integer)'::regprocedure),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_homograph_candidates_for_job_v1(p_job_id uuid, p_limit integer DEFAULT 20)
 RETURNS TABLE(item_id uuid, main_lexeme_id uuid, lemma text, pos text, main_article_ids bigint[], article_id bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH tok AS (
    SELECT DISTINCT ON (i.lexeme_id) i.id AS item_id, l.id AS lexeme_id, l.lemma, l.pos
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.current_stage = 'semantic_audit'
      -- promoted in this job OR already verified (skipped checks): every
      -- analysed word gets the full picture (R9-auto, 14.10.2026)
      AND (i.result_summary->>'promotion_status' = 'promoted' OR i.status = 'done')
      AND l.homograph_key = ''
      AND l.pos IN ('verb', 'noun', 'adjective', 'determiner')
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      AND NOT public.d10_item_stage2_v1(i.id)
    ORDER BY i.lexeme_id, i.id
  ),
  arts AS (
    -- rejected homographs of the main card's binding
    SELECT t.item_id, t.lexeme_id, x::bigint AS article_id
    FROM tok t
    JOIN private.authoritative_morphology_article_bindings_v2 b
      ON b.lexeme_id = t.lexeme_id AND b.is_active AND b.pos = t.pos
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(b.evidence->'rejectedHomographArticleIds') = 'array'
           THEN b.evidence->'rejectedHomographArticleIds' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
    UNION
    -- article candidates of the Ordbøkene token check of this item
    SELECT t.item_id, t.lexeme_id, x::bigint
    FROM tok t
    JOIN public.lexeme_source_checks sc
      ON sc.item_id = t.item_id AND sc.source = 'Ordbokene' AND sc.query_type = 'token'
     AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'candidate_article_ids') = 'array'
           THEN sc.evidence->'raw_preview'->'candidate_article_ids' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
  )
  SELECT a.item_id, a.lexeme_id, t.lemma, t.pos,
         coalesce((SELECT array_agg(DISTINCT b.article_id ORDER BY b.article_id)
           FROM private.authoritative_morphology_article_bindings_v2 b
           WHERE b.lexeme_id=a.lexeme_id AND b.is_active AND b.dictionary_code='bm'
             AND b.pos=t.pos),'{}'::bigint[]), a.article_id
  FROM arts a JOIN tok t ON t.item_id = a.item_id
  WHERE NOT EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 own
    WHERE own.lexeme_id=a.lexeme_id AND own.is_active AND own.dictionary_code='bm'
      AND own.article_id=a.article_id AND own.pos=t.pos)
    -- C-1113-17 (D17): a decision counts only if it was made within THIS analysis (after the job started);
    -- older decisions (skipped / r8_same_forms) are decided again from the fresh article
    AND NOT EXISTS (SELECT 1 FROM private.d10_homograph_article_decisions_v1 d
                    WHERE d.main_lexeme_id = a.lexeme_id AND d.article_id = a.article_id
                      AND d.decided_at >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id))
    -- C-1113-22: articles of existing R9 cards (homograph_key <> '') are decided again too (R9 -> R8 possible);
    -- only an article bound to another main card of this lemma and part of speech stays out
    AND NOT EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 ob
                    JOIN public.lexemes ol ON ol.id = ob.lexeme_id
                    WHERE ob.article_id = a.article_id AND ob.is_active
                      AND ol.lemma = t.lemma AND ol.pos = t.pos AND coalesce(ol.homograph_key, '') = '')
  ORDER BY a.lexeme_id, a.article_id
  LIMIT greatest(1, least(coalesce(p_limit, 20), 100));
$function$
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_homograph_candidates_for_job_v1(p_job_id uuid, p_limit integer DEFAULT 20)
 RETURNS TABLE(item_id uuid, main_lexeme_id uuid, lemma text, pos text, main_article_ids bigint[], article_id bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH tok AS (
    SELECT DISTINCT ON (i.lexeme_id) i.id AS item_id, l.id AS lexeme_id, l.lemma, l.pos
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.current_stage = 'semantic_audit'
      -- promoted in this job OR already verified (skipped checks): every
      -- analysed word gets the full picture (R9-auto, 14.10.2026)
      AND (i.result_summary->>'promotion_status' = 'promoted' OR i.status = 'done')
      AND l.homograph_key = ''
      AND l.pos IN ('verb', 'noun', 'adjective', 'determiner')
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      AND NOT public.d10_item_stage2_v1(i.id)
    ORDER BY i.lexeme_id, i.id
  ),
  arts AS (
    -- rejected homographs of the main card's binding
    SELECT t.item_id, t.lexeme_id, x::bigint AS article_id
    FROM tok t
    JOIN private.authoritative_morphology_article_bindings_v2 b
      ON b.lexeme_id = t.lexeme_id AND b.is_active AND b.pos = t.pos
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(b.evidence->'rejectedHomographArticleIds') = 'array'
           THEN b.evidence->'rejectedHomographArticleIds' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
    UNION
    -- article candidates of the Ordbøkene token check of this item
    SELECT t.item_id, t.lexeme_id, x::bigint
    FROM tok t
    JOIN public.lexeme_source_checks sc
      ON sc.item_id = t.item_id AND sc.source = 'Ordbokene' AND sc.query_type = 'token'
     AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'candidate_article_ids') = 'array'
           THEN sc.evidence->'raw_preview'->'candidate_article_ids' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
  )
  SELECT a.item_id, a.lexeme_id, t.lemma, t.pos,
         public.d10_lexeme_article_ids_v1(a.lexeme_id), a.article_id
  FROM arts a JOIN tok t ON t.item_id = a.item_id
  WHERE NOT (a.article_id = ANY (public.d10_lexeme_article_ids_v1(a.lexeme_id)))
    -- C-1113-17 (D17): a decision counts only if it was made within THIS analysis (after the job started);
    -- older decisions (skipped / r8_same_forms) are decided again from the fresh article
    AND NOT EXISTS (SELECT 1 FROM private.d10_homograph_article_decisions_v1 d
                    WHERE d.main_lexeme_id = a.lexeme_id AND d.article_id = a.article_id
                      AND d.decided_at >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id))
    -- C-1113-22: articles of existing R9 cards (homograph_key <> '') are decided again too (R9 -> R8 possible);
    -- only an article bound to another main card of this lemma and part of speech stays out
    AND NOT EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 ob
                    JOIN public.lexemes ol ON ol.id = ob.lexeme_id
                    WHERE ob.article_id = a.article_id AND ob.is_active
                      AND ol.lemma = t.lemma AND ol.pos = t.pos AND coalesce(ol.homograph_key, '') = '')
  ORDER BY a.lexeme_id, a.article_id
  LIMIT greatest(1, least(coalesce(p_limit, 20), 100));
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112206_LIVE_FUNCTION_CHANGED'; END IF;
INSERT INTO private.d10_open16_backup_v1(key,payload) VALUES ('function:d10_homograph_candidates_for_job_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_homograph_candidates_for_job_v1(p_job_id uuid, p_limit integer DEFAULT 20)
 RETURNS TABLE(item_id uuid, main_lexeme_id uuid, lemma text, pos text, main_article_ids bigint[], article_id bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH tok AS (
    SELECT DISTINCT ON (i.lexeme_id) i.id AS item_id, l.id AS lexeme_id, l.lemma, l.pos
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.current_stage = 'semantic_audit'
      -- promoted in this job OR already verified (skipped checks): every
      -- analysed word gets the full picture (R9-auto, 14.10.2026)
      AND (i.result_summary->>'promotion_status' = 'promoted' OR i.status = 'done')
      AND l.homograph_key = ''
      AND l.pos IN ('verb', 'noun', 'adjective', 'determiner')
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      AND NOT public.d10_item_stage2_v1(i.id)
    ORDER BY i.lexeme_id, i.id
  ),
  arts AS (
    -- rejected homographs of the main card's binding
    SELECT t.item_id, t.lexeme_id, x::bigint AS article_id
    FROM tok t
    JOIN private.authoritative_morphology_article_bindings_v2 b
      ON b.lexeme_id = t.lexeme_id AND b.is_active AND b.pos = t.pos
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(b.evidence->'rejectedHomographArticleIds') = 'array'
           THEN b.evidence->'rejectedHomographArticleIds' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
    UNION
    -- article candidates of the Ordbøkene token check of this item
    SELECT t.item_id, t.lexeme_id, x::bigint
    FROM tok t
    JOIN public.lexeme_source_checks sc
      ON sc.item_id = t.item_id AND sc.source = 'Ordbokene' AND sc.query_type = 'token'
     AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'candidate_article_ids') = 'array'
           THEN sc.evidence->'raw_preview'->'candidate_article_ids' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
  )
  SELECT a.item_id, a.lexeme_id, t.lemma, t.pos,
         coalesce((SELECT array_agg(DISTINCT b.article_id ORDER BY b.article_id)
           FROM private.authoritative_morphology_article_bindings_v2 b
           WHERE b.lexeme_id=a.lexeme_id AND b.is_active AND b.dictionary_code='bm'
             AND b.pos=t.pos),'{}'::bigint[]), a.article_id
  FROM arts a JOIN tok t ON t.item_id = a.item_id
  WHERE NOT EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 own
    WHERE own.lexeme_id=a.lexeme_id AND own.is_active AND own.dictionary_code='bm'
      AND own.article_id=a.article_id AND own.pos=t.pos)
    -- C-1113-17 (D17): a decision counts only if it was made within THIS analysis (after the job started);
    -- older decisions (skipped / r8_same_forms) are decided again from the fresh article
    AND NOT EXISTS (SELECT 1 FROM private.d10_homograph_article_decisions_v1 d
                    WHERE d.main_lexeme_id = a.lexeme_id AND d.article_id = a.article_id
                      AND d.decided_at >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id))
    -- C-1113-22: articles of existing R9 cards (homograph_key <> '') are decided again too (R9 -> R8 possible);
    -- only an article bound to another main card of this lemma and part of speech stays out
    AND NOT EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 ob
                    JOIN public.lexemes ol ON ol.id = ob.lexeme_id
                    WHERE ob.article_id = a.article_id AND ob.is_active
                      AND ol.lemma = t.lemma AND ol.pos = t.pos AND coalesce(ol.homograph_key, '') = '')
  ORDER BY a.lexeme_id, a.article_id
  LIMIT greatest(1, least(coalesce(p_limit, 20), 100));
$function$
$new$; END $guard$;


INSERT INTO private.d10_open16_backup_v1(key,payload)
SELECT 'invalid-card:'||l.id,to_jsonb(l) FROM public.lexemes l
WHERE l.id='4279bf63-cf25-4d78-b850-50e74da28c1c' AND l.lemma='hardt' AND l.pos='noun'
ON CONFLICT DO NOTHING;
UPDATE public.lexemes SET dictionary_status='excluded',is_learning_lexeme=false,
 dictionary_exclusion_reason='C-1122-06: registered source confirms adjective form, not noun; retained for review',updated_at=now()
WHERE id='4279bf63-cf25-4d78-b850-50e74da28c1c' AND lemma='hardt' AND pos='noun'
 AND source='pipeline_promotion' AND NOT EXISTS(
 SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 b
 WHERE b.lexeme_id=lexemes.id AND b.is_active AND b.pos='noun');
