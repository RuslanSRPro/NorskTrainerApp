-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.expression_catalog_before_write()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.normalized_key is null or new.normalized_key = '' then
    new.normalized_key := normalize_expression_key(coalesce(new.lemma, new.display_form));
  end if;

  if new.display_form is null or new.display_form = '' then
    new.display_form := new.lemma;
  end if;

  new.updated_at := now();

  return new;
end;
$function$
