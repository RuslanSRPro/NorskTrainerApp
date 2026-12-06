-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.reject_legacy_form_write_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  raise exception using
    errcode = '55000',
    message = 'D10_LEGACY_FORM_WRITE_DISABLED';
end;
$function$
