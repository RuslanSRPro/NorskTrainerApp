-- live definition (pg_get_functiondef), overloads: 1

-- args: p_batch_size integer, p_below_version integer, p_ingestion_version text, p_include_lexemes boolean, p_include_expressions boolean
CREATE OR REPLACE FUNCTION public.seed_verification_refresh_batches(p_batch_size integer DEFAULT 25, p_below_version integer DEFAULT NULL::integer, p_ingestion_version text DEFAULT 'verification_refresh_v1'::text, p_include_lexemes boolean DEFAULT true, p_include_expressions boolean DEFAULT true)
 RETURNS TABLE(job_id uuid, item_type text, item_count integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_sources text[] := array['NAOB', 'Ordbokene', 'Lexin', 'Språkrådet', 'Wiktionary'];
  v_job_id uuid;
  v_batch record;
  v_lemma_row record;
  v_item_id uuid;
  v_batch_count int;
begin
  ------------------------------------------------------------------------
  -- LEXEMES
  ------------------------------------------------------------------------
  if p_include_lexemes then
    for v_batch in
      with total as (
        select count(*) as cnt
        from public.lexemes
        where p_below_version is null
           or coalesce(verification_version, 0) < p_below_version
      ),
      numbered as (
        select
          l.id,
          ntile(
            greatest(1, ceil(total.cnt / p_batch_size::numeric)::int)
          ) over (order by l.updated_at asc, l.id asc) as ntile_group
        from public.lexemes l, total
        where p_below_version is null
           or coalesce(l.verification_version, 0) < p_below_version
      )
      select
        array_agg(id) as ids,
        ntile_group
      from numbered
      group by ntile_group
    loop
      -- Новый job на этот батч.
      v_job_id := public.create_empty_text_analysis_job(
        p_text := 'verification_refresh: lexemes batch (' || array_length(v_batch.ids, 1) || ' items)',
        p_user_id := null,
        p_ingestion_version := p_ingestion_version
      );

      v_batch_count := 0;

      for v_lemma_row in
        select l.id as lexeme_id, l.lemma, l.pos
        from public.lexemes l
        where l.id = any(v_batch.ids)
      loop
        insert into public.lexeme_processing_items (
          job_id, expression_id, lexeme_id, raw_input, normalized_input,
          normalized_lemma, surface_form, pos, match_type,
          status, current_stage, attempt_count, max_attempts,
          result_summary
        )
        values (
          v_job_id, null, null, v_lemma_row.lemma, v_lemma_row.lemma,
          v_lemma_row.lemma, v_lemma_row.lemma, v_lemma_row.pos, 'token',
          'pending', 'source_checks', 0, 3,
          jsonb_build_object(
            'ingestion_version', p_ingestion_version,
            'refresh_source_lexeme_id', v_lemma_row.lexeme_id
          )
        )
        returning id into v_item_id;

        insert into public.lexeme_source_checks (
          job_id, item_id, lexeme_id, source, stage, query, surface_form,
          query_type, status, attempt_count, max_attempts, evidence, urls,
          verification_version
        )
        select
          v_job_id, v_item_id, v_lemma_row.lexeme_id, s, 'lemma',
          v_lemma_row.lemma, v_lemma_row.lemma, 'token', 'pending', 0, 3,
          '{}'::jsonb, '[]'::jsonb, 1
        from unnest(v_sources) as s;

        v_batch_count := v_batch_count + 1;
      end loop;

      update public.lexeme_processing_jobs
      set total_items = v_batch_count,
          summary = jsonb_build_object(
            'ingestion_version', p_ingestion_version,
            'total_items', v_batch_count,
            'refresh_type', 'lexemes'
          ),
          updated_at = now()
      where id = v_job_id;

      job_id := v_job_id;
      item_type := 'lexemes';
      item_count := v_batch_count;
      return next;
    end loop;
  end if;

  ------------------------------------------------------------------------
  -- EXPRESSIONS
  ------------------------------------------------------------------------
  if p_include_expressions then
    for v_batch in
      with total as (
        select count(*) as cnt
        from public.expression_catalog
        where p_below_version is null
           or coalesce(verification_version, 0) < p_below_version
      ),
      numbered as (
        select
          e.id,
          ntile(
            greatest(1, ceil(total.cnt / p_batch_size::numeric)::int)
          ) over (order by e.updated_at asc, e.id asc) as ntile_group
        from public.expression_catalog e, total
        where p_below_version is null
           or coalesce(e.verification_version, 0) < p_below_version
      )
      select
        array_agg(id) as ids,
        ntile_group
      from numbered
      group by ntile_group
    loop
      v_job_id := public.create_empty_text_analysis_job(
        p_text := 'verification_refresh: expressions batch (' || array_length(v_batch.ids, 1) || ' items)',
        p_user_id := null,
        p_ingestion_version := p_ingestion_version
      );

      v_batch_count := 0;

      for v_lemma_row in
        select e.id as expression_id, e.lemma, e.lexeme_id
        from public.expression_catalog e
        where e.id = any(v_batch.ids)
      loop
        insert into public.lexeme_processing_items (
          job_id, expression_id, lexeme_id, raw_input, normalized_input,
          normalized_lemma, surface_form, pos, match_type,
          status, current_stage, attempt_count, max_attempts,
          result_summary
        )
        values (
          v_job_id, v_lemma_row.expression_id, null, v_lemma_row.lemma, v_lemma_row.lemma,
          v_lemma_row.lemma, v_lemma_row.lemma, 'expression', 'expression',
          'pending', 'source_checks', 0, 3,
          jsonb_build_object(
            'ingestion_version', p_ingestion_version,
            'refresh_source_expression_id', v_lemma_row.expression_id
          )
        )
        returning id into v_item_id;

        insert into public.lexeme_source_checks (
          job_id, item_id, lexeme_id, source, stage, query, surface_form,
          query_type, status, attempt_count, max_attempts, evidence, urls,
          verification_version
        )
        select
          v_job_id, v_item_id, v_lemma_row.lexeme_id, s, 'lemma',
          v_lemma_row.lemma, v_lemma_row.lemma, 'expression', 'pending', 0, 3,
          '{}'::jsonb, '[]'::jsonb, 1
        from unnest(v_sources) as s;

        v_batch_count := v_batch_count + 1;
      end loop;

      update public.lexeme_processing_jobs
      set total_items = v_batch_count,
          summary = jsonb_build_object(
            'ingestion_version', p_ingestion_version,
            'total_items', v_batch_count,
            'refresh_type', 'expressions'
          ),
          updated_at = now()
      where id = v_job_id;

      job_id := v_job_id;
      item_type := 'expressions';
      item_count := v_batch_count;
      return next;
    end loop;
  end if;

  return;
end;
$function$
