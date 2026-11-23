SET statement_timeout='15s'; SET lock_timeout='5s';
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
      AND (NOT public.d10_item_stage2_v1(i.id) OR NOT EXISTS (
        SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 own
        WHERE own.lexeme_id=l.id AND own.is_active AND own.dictionary_code='bm' AND own.pos=l.pos))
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
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112207_LIVE_FUNCTION_CHANGED'; END IF;
INSERT INTO private.d10_open16_backup_v1(key,payload) VALUES('function:stage2-identity-before',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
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
      AND (NOT public.d10_item_stage2_v1(i.id) OR NOT EXISTS (
        SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 own
        WHERE own.lexeme_id=l.id AND own.is_active AND own.dictionary_code='bm' AND own.pos=l.pos))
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
