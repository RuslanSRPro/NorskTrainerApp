-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_keep_confirmed_evidence_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
begin
  new.verification_evidence := private.d10_keep_confirmed_evidence_v1(old.verification_evidence, new.verification_evidence);
  return new;
exception when others then
  raise warning 'd10 keep confirmed evidence (%): %', new.id, sqlerrm;   -- never blocks the pipeline
  return new;
end;
$function$
