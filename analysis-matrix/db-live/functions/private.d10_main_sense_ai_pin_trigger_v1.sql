-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_main_sense_ai_pin_trigger_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  IF NEW.lexeme_id IS NOT NULL AND NEW.source = 'lexin' AND NEW.reason IN ('lexin_order', 'lexin_order_repinned')
     AND (TG_OP = 'INSERT' OR OLD.main_ref IS DISTINCT FROM NEW.main_ref) THEN
    PERFORM private.d10_main_sense_ai_enqueue_v1(NEW.lexeme_id, NEW.main_ref);
  END IF;
  RETURN NEW;
END $function$
