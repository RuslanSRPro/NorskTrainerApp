-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_expr_category_after_insert_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  IF NEW.category IS NULL AND nullif(btrim(NEW.lemma), '') IS NOT NULL THEN
    INSERT INTO private.d10_expr_category_queue_v1 (expression_id, reason) VALUES (NEW.id, 'missing')
    ON CONFLICT (expression_id) DO NOTHING;
  END IF;
  RETURN NULL;
END $function$
