-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_expression_text_clean_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
BEGIN
  IF NEW.lemma IS NOT NULL THEN
    NEW.lemma := btrim(regexp_replace(replace(NEW.lemma, chr(160), ' '), '\\s+', ' ', 'g'));
  END IF;
  IF NEW.display_form IS NOT NULL THEN
    NEW.display_form := btrim(regexp_replace(replace(NEW.display_form, chr(160), ' '), '\\s+', ' ', 'g'));
  END IF;
  RETURN NEW;
END
$function$
