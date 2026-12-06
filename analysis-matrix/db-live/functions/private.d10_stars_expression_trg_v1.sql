-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_stars_expression_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
begin
  if tg_op = 'DELETE' then
    delete from public.verification_stars_v1 where entity_type = 'expression' and entity_id = old.id;
    return old;
  end if;
  begin
    perform private.d10_stars_upsert_v1('expression', new.id, new.verification_evidence, 'expression');
  exception when others then
    raise warning 'd10 stars (expression %): %', new.id, sqlerrm;
  end;
  return new;
end;
$function$
