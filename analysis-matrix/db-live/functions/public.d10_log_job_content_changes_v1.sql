-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_log_job_content_changes_v1(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_run_id text;
  v_logged integer := 0;
  r record;
  v_old jsonb;
  v_new jsonb;
  v_old_d jsonb;
  v_new_d jsonb;
  v_key text;
begin
  -- jobs started before this migration have no "before": nothing to compare
  if not exists (select 1 from private.d10_job_content_before_v1 b where b.job_id = p_job_id) then
    return 0;
  end if;

  select coalesce(j.summary->>'run_id', 'text-analysis-' || j.id::text)
    into v_run_id
    from public.lexeme_processing_jobs j where j.id = p_job_id;
  v_run_id := coalesce(v_run_id, 'text-analysis-' || p_job_id::text);

  for r in
    select e.entity_table, e.entity_id, max(e.lemma) as lemma
      from (
        select 'lexemes'::text as entity_table, i.lexeme_id as entity_id, l.lemma
          from public.lexeme_processing_items i
          join public.lexemes l on l.id = i.lexeme_id
         where i.job_id = p_job_id and i.lexeme_id is not null
        union all
        select 'expression_catalog', i.expression_id, x.lemma
          from public.lexeme_processing_items i
          join public.expression_catalog x on x.id = i.expression_id
         where i.job_id = p_job_id and i.expression_id is not null
        union all
        select b.entity_table, b.entity_id, b.lemma
          from private.d10_job_content_before_v1 b
         where b.job_id = p_job_id
      ) e
     group by e.entity_table, e.entity_id
  loop
    begin
      select b.content into v_old
        from private.d10_job_content_before_v1 b
       where b.job_id = p_job_id and b.entity_table = r.entity_table and b.entity_id = r.entity_id;
      v_old := coalesce(v_old, '{}'::jsonb);
      v_new := public.d10_entity_content_v1(r.entity_table, r.entity_id);

      -- only the parts that changed
      v_old_d := '{}'::jsonb;
      v_new_d := '{}'::jsonb;
      for v_key in
        select k from jsonb_object_keys(v_old) k
        union
        select k from jsonb_object_keys(v_new) k
      loop
        if (v_old -> v_key) is distinct from (v_new -> v_key) then
          v_old_d := v_old_d || jsonb_build_object(v_key, coalesce(v_old -> v_key, 'null'::jsonb));
          v_new_d := v_new_d || jsonb_build_object(v_key, coalesce(v_new -> v_key, 'null'::jsonb));
        end if;
      end loop;

      if v_new_d <> '{}'::jsonb then
        perform public.log_lexicon_final_change(
          r.entity_table,
          case when r.entity_table = 'lexemes' then 'lexeme' else 'expression' end,
          r.entity_id,
          r.lemma,
          v_run_id,
          'content_version',
          'final-versioning',
          v_old_d,
          v_new_d,
          5,
          1,
          'final-versioning',
          p_job_id::text,
          'final-versioning');
        v_logged := v_logged + 1;
      end if;
    exception when others then
      raise warning 'd10_log_job_content_changes_v1 % %/% failed: %',
        p_job_id, r.entity_table, r.entity_id, sqlerrm;
    end;
  end loop;

  -- the "before" of old jobs is no longer needed
  delete from private.d10_job_content_before_v1 where captured_at < now() - interval '14 days';

  return v_logged;
exception when others then
  raise warning 'd10_log_job_content_changes_v1 % failed: %', p_job_id, sqlerrm;
  return -1;
end;
$function$
