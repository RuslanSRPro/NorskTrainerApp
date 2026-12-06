-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_identity_index_trg_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE ids uuid[]; id uuid;
BEGIN
 IF TG_TABLE_NAME='lexemes' THEN ids:=ARRAY[CASE WHEN TG_OP='DELETE' THEN OLD.id ELSE NEW.id END];
 ELSE ids:=ARRAY[CASE WHEN TG_OP<>'INSERT' THEN OLD.lexeme_id END,CASE WHEN TG_OP<>'DELETE' THEN NEW.lexeme_id END];END IF;
 FOR id IN SELECT DISTINCT x FROM unnest(ids) x WHERE x IS NOT NULL LOOP PERFORM private.d10_identity_reindex_v2(id);END LOOP;
 RETURN NULL;
END $function$
