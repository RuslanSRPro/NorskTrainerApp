-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_expr_category_before_insert_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  IF NEW.category IS NULL THEN
    NEW.category := private.d10_expr_category_rule_v1(NEW.lemma);
    IF NEW.category IS NOT NULL THEN
      NEW.category_source := 'rule'; NEW.category_confidence := 'high'; NEW.category_updated_at := now();
    END IF;
  END IF;
  RETURN NEW;
END $function$
