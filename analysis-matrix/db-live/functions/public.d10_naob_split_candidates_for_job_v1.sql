-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_limit integer
CREATE OR REPLACE FUNCTION public.d10_naob_split_candidates_for_job_v1(p_job_id uuid, p_limit integer DEFAULT 3)
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT DISTINCT l.id, l.lemma, l.pos
  FROM public.lexeme_processing_items i
  JOIN public.lexemes l ON l.id = i.lexeme_id
  WHERE i.job_id = p_job_id AND i.match_type = 'token'
    AND i.current_stage = 'semantic_audit'
    AND l.pos = 'noun' AND coalesce(l.homograph_key, '') = ''
    AND l.dictionary_status IS DISTINCT FROM 'excluded'
    AND NOT EXISTS (SELECT 1 FROM public.lexeme_form_display_v2 f WHERE f.lexeme_id = l.id)
    AND NOT EXISTS (SELECT 1 FROM public.lexeme_compound_head_forms_v1 h WHERE h.lexeme_id = l.id)
    AND NOT EXISTS (SELECT 1 FROM private.d10_job_naob_split_v1 s WHERE s.job_id = p_job_id AND s.lexeme_id = l.id)
    -- D10 27.10.2026: Ordbøkene has exact-headword articles of this lemma and
    -- part of speech (found by this job) -> the Ordbøkene homograph step
    -- divides it, never NAOB
    AND NOT EXISTS (
      SELECT 1
      FROM public.lexeme_processing_items oi
      JOIN public.lexeme_source_checks sc
        ON sc.item_id = oi.id AND sc.source = 'Ordbokene'
      WHERE oi.job_id = p_job_id
        AND lower(btrim(oi.normalized_lemma)) = lower(btrim(l.lemma))
        AND oi.pos = l.pos
        -- the check was asked for THIS part of speech (Ordbøkene POS filter):
        -- its article lists hold only articles of that part of speech (204:
        -- spille verb -> 56060, 56061; the noun 56059 is not in the list),
        -- while candidate_article_count counts every part of speech and is
        -- never used here
        AND sc.evidence->>'requested_pos' = l.pos
        AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
        AND sc.evidence->'raw_preview'->>'lookup_scope' = 'e'
        AND (
          (jsonb_typeof(sc.evidence->'raw_preview'->'candidate_article_ids') = 'array'
            AND jsonb_array_length(sc.evidence->'raw_preview'->'candidate_article_ids') > 0)
          OR (jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
            AND jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') > 0)
        )
    )
    -- D10 27.10.2026: the card is already bound to Ordbøkene articles
    -- (read the same way as d10_inject_homograph_item_v1: to_jsonb of the ids)
    AND NOT coalesce((
      SELECT jsonb_typeof(b.ids) = 'array' AND jsonb_array_length(b.ids) > 0
      FROM (SELECT to_jsonb(public.d10_lexeme_article_ids_v1(l.id)) AS ids) b
    ), false)
  ORDER BY l.lemma, l.id
  LIMIT greatest(1, least(coalesce(p_limit, 3), 20));
$function$
