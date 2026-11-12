-- live definition (pg_get_functiondef), overloads: 

-- args: p_job_id uuid, p_limit integer
CREATE OR REPLACE FUNCTION public.d10_homograph_candidates_for_job_v1(p_job_id uuid, p_limit integer DEFAULT 20)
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
    AND NOT EXISTS (SELECT 1 FROM private.d10_homograph_article_decisions_v1 d
                    WHERE d.main_lexeme_id = a.lexeme_id AND d.article_id = a.article_id)
    AND NOT EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 ob
                    JOIN public.lexemes ol ON ol.id = ob.lexeme_id
                    WHERE ob.article_id = a.article_id AND ob.is_active
                      AND ol.lemma = t.lemma AND ol.pos = t.pos)
  ORDER BY a.lexeme_id, a.article_id
  LIMIT greatest(1, least(coalesce(p_limit, 20), 100));
$function$
