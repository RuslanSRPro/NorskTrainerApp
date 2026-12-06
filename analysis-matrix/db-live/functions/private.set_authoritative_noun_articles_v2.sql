-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.set_authoritative_noun_articles_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  new.accepted_articles := case
    when new.pos = 'noun' then private.authoritative_noun_articles_v2(
      new.snapshot_id,
      new.lemma
    )
    else '{}'::text[]
  end;
  return new;
end;
$function$
