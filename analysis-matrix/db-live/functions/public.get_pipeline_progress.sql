-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pipeline_id uuid
CREATE OR REPLACE FUNCTION public.get_pipeline_progress(p_pipeline_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_result jsonb;
begin

  select jsonb_build_object(

    'pipeline_id', p.id,
    'status', p.status,

    'verification_pending',
    (
      select count(*)
      from lexeme_source_checks
      where status in ('pending', 'processing')
    ),

    'semantic_pending',
    (
      select count(*)
      from lexeme_semantic_enrichment
      where status in ('pending', 'processing')
    ),

    'expression_semantic_pending',
    (
      select count(*)
      from expression_semantic_enrichment
      where status in ('pending', 'processing')
    ),

    'normalization_pending',
    (
      select count(*)
      from canonical_semantic_units
      where relation_status in ('pending', 'processing')
    )

  )
  into v_result
  from linguistic_pipeline_runs p
  where p.id = p_pipeline_id;

  return v_result;
end;
$function$
