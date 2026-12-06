-- live definition (pg_get_functiondef), overloads: 1

-- args: p_input_text text, p_user_id text, p_max_window integer, p_create_source_checks boolean
CREATE OR REPLACE FUNCTION public.create_processing_job_from_text(p_input_text text, p_user_id text DEFAULT NULL::text, p_max_window integer DEFAULT 4, p_create_source_checks boolean DEFAULT true)
 RETURNS TABLE(job_id uuid, total_items integer, source_checks_created integer)
 LANGUAGE plpgsql
AS $function$
declare
  v_job_id uuid;
  v_total_items integer := 0;
  v_source_checks integer := 0;
begin
  insert into lexeme_processing_jobs (
    user_id,
    input_type,
    input_text,
    status,
    started_at
  )
  values (
    p_user_id,
    'text',
    p_input_text,
    'processing',
    now()
  )
  returning id into v_job_id;

  insert into lexeme_processing_items (
    job_id,
    lexeme_id,
    expression_id,
    raw_input,
    normalized_input,
    normalized_lemma,
    surface_form,
    pos,
    match_type,
    status,
    current_stage,
    result_summary
  )
  select
    v_job_id,
    case
      when c.source_table = 'expression_catalog' then null
      else c.lexeme_id
    end as lexeme_id,
    case
      when c.source_table = 'expression_catalog' then c.lexeme_id
      else null
    end as expression_id,
    c.matched_text,
    c.normalized_text,
    c.lemma,
    c.surface_form,
    c.pos,
    c.match_type,
    'pending',
    'local_lookup',
    jsonb_build_object(
      'match_kind', c.match_kind,
      'source_table', c.source_table,
      'start_token', c.start_token,
      'end_token', c.end_token,
      'token_count', c.token_count,
      'confidence', c.confidence
    )
  from analyze_text_local_candidates(p_input_text, p_max_window) c;

  get diagnostics v_total_items = row_count;

  if p_create_source_checks then
    v_source_checks := create_source_checks_for_job(v_job_id);
  end if;

  perform recalculate_lexeme_processing_job(v_job_id);

  return query
  select
    v_job_id,
    v_total_items,
    v_source_checks;
end;
$function$
