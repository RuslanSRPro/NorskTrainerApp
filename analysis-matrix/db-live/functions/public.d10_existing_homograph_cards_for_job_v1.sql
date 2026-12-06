-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_existing_homograph_cards_for_job_v1(p_job_id uuid)
 RETURNS TABLE(card_lexeme_id uuid, main_lexeme_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT DISTINCT c.id, m.id
  FROM public.lexeme_processing_items i
  JOIN public.lexemes m ON m.id = i.lexeme_id AND m.homograph_key = ''
  JOIN public.lexemes c ON c.lemma = m.lemma AND c.pos = m.pos AND c.homograph_key <> ''
    AND c.dictionary_status IS DISTINCT FROM 'excluded'  -- d10_skip_excluded (20.10.2026)
  WHERE i.job_id = p_job_id AND i.match_type = 'token'
    AND i.current_stage = 'semantic_audit'
    AND (i.result_summary->>'promotion_status' = 'promoted' OR i.status = 'done')
    -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
    AND NOT public.d10_item_stage2_v1(i.id)
    AND NOT EXISTS (SELECT 1 FROM private.d10_job_homograph_injections_v1 j
                    WHERE j.job_id = p_job_id AND j.card_lexeme_id = c.id)
    AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                    WHERE o.job_id = p_job_id AND o.lexeme_id = c.id);
$function$
