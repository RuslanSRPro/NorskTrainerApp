-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_confirmed_duplicate_link_guard_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 IF NEW.reason='confirmed_unit_duplicate' AND NEW.state='hidden' THEN
  NEW.visible_lexeme_id:=private.d10_canonical_card_id_v1(NEW.visible_lexeme_id);
  IF NEW.visible_lexeme_id=NEW.hidden_lexeme_id THEN RAISE EXCEPTION 'DUPLICATE_IDENTITY_CYCLE'; END IF;
 END IF;
 RETURN NEW;
END $function$
