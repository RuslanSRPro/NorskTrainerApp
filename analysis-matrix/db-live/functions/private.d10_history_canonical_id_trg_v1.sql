-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_history_canonical_id_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 NEW.lexeme_id:=private.d10_canonical_card_id_v1(NEW.lexeme_id);
 RETURN NEW;
END $function$
