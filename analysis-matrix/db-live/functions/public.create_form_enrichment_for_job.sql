-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.create_form_enrichment_for_job(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_count integer;
begin
  insert into lexeme_form_enrichment (
    item_id,
    job_id,
    lexeme_id,
    expression_id,
    surface_form,
    normalized_lemma,
    pos,
    status
  )
  select
    i.id,
    i.job_id,
    i.lexeme_id,
    i.expression_id,
    i.surface_form,
    i.normalized_lemma,
    i.pos,
    'pending'
  from lexeme_processing_items i
  where i.job_id = p_job_id
    and i.pos is distinct from 'expression'
  on conflict (item_id) do nothing;

  get diagnostics v_count = row_count;
  return v_count;
end;
$function$
