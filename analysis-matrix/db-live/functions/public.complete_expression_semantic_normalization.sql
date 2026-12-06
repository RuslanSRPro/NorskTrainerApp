-- live definition (pg_get_functiondef), overloads: 1

-- args: p_enrichment_id uuid, p_semantic_unit_id uuid
CREATE OR REPLACE FUNCTION public.complete_expression_semantic_normalization(p_enrichment_id uuid, p_semantic_unit_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  update public.expression_semantic_enrichment
  set
    normalization_status = 'done',
    semantic_unit_id = p_semantic_unit_id,
    updated_at = now()
  where id = p_enrichment_id;
end;
$function$
