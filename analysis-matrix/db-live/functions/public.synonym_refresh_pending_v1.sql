-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.synonym_refresh_pending_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_synonym_queue_v2 (02.11.2026): queue state, read only.
  SELECT jsonb_build_object(
    'pending_cards', (SELECT count(DISTINCT entity_id) FROM private.synonym_card_change_queue_v1),
    'pending_columns', (SELECT count(DISTINCT lexeme_id) FROM private.synonym_column_queue_v1),
    'oldest_age_s', round(extract(epoch FROM clock_timestamp() - least(
        (SELECT min(requested_at) FROM private.synonym_card_change_queue_v1),
        (SELECT min(requested_at) FROM private.synonym_column_queue_v1)))::numeric, 1));
$function$
