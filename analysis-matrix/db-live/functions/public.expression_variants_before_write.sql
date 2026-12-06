-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.expression_variants_before_write()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.normalized_variant is null or new.normalized_variant = '' then
    new.normalized_variant := normalize_expression_key(new.variant_text);
  end if;

  new.updated_at := now();

  return new;
end;
$function$
