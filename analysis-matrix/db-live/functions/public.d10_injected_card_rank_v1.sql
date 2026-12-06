-- live definition (pg_get_functiondef), overloads: 1

-- args: p_item_id uuid, p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.d10_injected_card_rank_v1(p_item_id uuid, p_lexeme_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT CASE
    WHEN EXISTS (SELECT 1 FROM private.d10_job_homograph_injections_v1 h
                 WHERE h.item_id = p_item_id AND h.card_lexeme_id = p_lexeme_id) THEN 0
    WHEN EXISTS (SELECT 1 FROM private.d10_job_homograph_injections_v1 h
                 WHERE h.item_id = p_item_id) THEN 2
    ELSE 1 END;
$function$
