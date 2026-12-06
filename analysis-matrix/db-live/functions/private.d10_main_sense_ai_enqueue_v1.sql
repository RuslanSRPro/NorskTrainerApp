-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_main_ref text
CREATE OR REPLACE FUNCTION private.d10_main_sense_ai_enqueue_v1(p_lexeme_id uuid, p_main_ref text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  IF p_lexeme_id IS NULL OR jsonb_array_length(private.d10_main_sense_entries_v1(p_lexeme_id)) < 2 THEN RETURN false; END IF;
  INSERT INTO private.d10_main_sense_ai_queue_v1 (lexeme_id, pinned_ref) VALUES (p_lexeme_id, p_main_ref)
  ON CONFLICT (lexeme_id) DO UPDATE SET status = 'pending', pinned_ref = EXCLUDED.pinned_ref, attempts = 0,
    lease_until = NULL, requested_at = now(), finished_at = NULL, last_error = NULL
  WHERE private.d10_main_sense_ai_queue_v1.pinned_ref IS DISTINCT FROM EXCLUDED.pinned_ref
     OR private.d10_main_sense_ai_queue_v1.status = 'failed';
  RETURN true;
END $function$
