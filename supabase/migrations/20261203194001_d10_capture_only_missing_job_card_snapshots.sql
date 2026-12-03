-- Capture newly linked cards on each pass. The primary key keeps the first snapshot if calls overlap.
CREATE OR REPLACE FUNCTION public.d10_capture_job_content_before_v1(p_job_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare
  v_count integer := 0;
begin
  insert into private.d10_job_content_before_v1 (job_id, entity_table, entity_id, lemma, content)
  select p_job_id, e.entity_table, e.entity_id, e.lemma,
         public.d10_entity_content_v1(e.entity_table, e.entity_id)
    from (
      select distinct 'lexemes'::text as entity_table, i.lexeme_id as entity_id, l.lemma
        from public.lexeme_processing_items i
        join public.lexemes l on l.id = i.lexeme_id
       where i.job_id = p_job_id and i.lexeme_id is not null
      union
      select distinct 'expression_catalog', i.expression_id, x.lemma
        from public.lexeme_processing_items i
        join public.expression_catalog x on x.id = i.expression_id
       where i.job_id = p_job_id and i.expression_id is not null
    ) e
   where not exists (
     select 1
       from private.d10_job_content_before_v1 b
      where b.job_id = p_job_id
        and b.entity_table = e.entity_table
        and b.entity_id = e.entity_id
   )
  on conflict (job_id, entity_table, entity_id) do nothing;
  get diagnostics v_count = row_count;
  return v_count;
exception when others then
  raise warning 'd10_capture_job_content_before_v1 % failed: %', p_job_id, sqlerrm;
  return -1;
end;
$function$;
