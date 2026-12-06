-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.enqueue_form_enrichment_for_job(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_count integer := 0;
begin
  insert into public.lexeme_form_enrichment (
    item_id,
    job_id,
    lexeme_id,
    expression_id,
    surface_form,
    normalized_lemma,
    pos,
    status,
    grammatical_features,
    accepted_variants,
    evidence,
    created_at,
    updated_at
  )
  select
    i.id,
    i.job_id,
    i.lexeme_id,
    i.expression_id,
    coalesce(i.surface_form, i.raw_input),
    i.normalized_lemma,
    coalesce(l.pos, i.pos),
    'pending',
    '{}'::jsonb,
    '[]'::jsonb,
    jsonb_build_object(
      'source', 'enqueue_form_enrichment_for_job',
      'version', 'form_enrichment_enqueue_v1'
    ),
    now(),
    now()
  from public.lexeme_processing_items i
  left join public.lexemes l
    on l.id = i.lexeme_id
  where i.job_id = p_job_id
    and i.lexeme_id is not null
    and not exists (
      select 1
      from public.lexeme_form_enrichment f
      where f.item_id = i.id
    );

  get diagnostics v_count = row_count;
  return v_count;
end;
$function$
