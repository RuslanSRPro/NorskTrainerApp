-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.refresh_lexeme360_binding_delete_set_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  PERFORM private.refresh_lexeme360_binding_set_v1(
    ARRAY(SELECT DISTINCT root_lexeme_id FROM old_binding_rows),
    ARRAY(SELECT DISTINCT expression_id FROM old_binding_rows)
  );
  RETURN NULL;
END;
$function$
