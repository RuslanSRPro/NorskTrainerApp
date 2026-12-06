-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate_id uuid
CREATE OR REPLACE FUNCTION private.synonym_card_change_apply_v1(p_candidate_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_synonym_no_recheck_v1 (07.11.2026): a card change no longer resets the pairs (no needs_manual_review, no
-- force_recheck). The candidate is only queued for the normal preparation, which resets a pair only when its
-- snapshot (the data the AI sees) changed. Manual recheck: force_recheck on the pair or enqueue with p_force.
BEGIN
  PERFORM public.d10_synonym_enqueue_refresh_v1(p_candidate_id, NULL, 'card_content_changed', false);
END;
$function$
