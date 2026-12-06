-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.trg_recalculate_job_after_item_change()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if tg_op = 'DELETE' then
    perform recalculate_lexeme_processing_job(old.job_id);
    return old;
  end if;

  perform recalculate_lexeme_processing_job(new.job_id);
  return new;
end;
$function$
