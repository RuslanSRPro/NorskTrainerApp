-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.sync_verified_expressions_to_lexemes()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare
  r record;
  counter integer := 0;
begin
  for r in
    select id
    from expression_catalog
    where verification in (
      'verified_dictionary',
      'verified_authoritative',
      'verified_multi_source',
      'verified_manual',
      'manual_approved'
    )
  loop
    perform sync_expression_to_lexemes(r.id);
    counter := counter + 1;
  end loop;

  return counter;
end;
$function$
