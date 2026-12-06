-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public._log_job_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  insert into _job_delete_audit(id, status, killed_by, txid, query)
  values (old.id, old.status, current_user, txid_current(), current_query());
  return old;
end $function$
