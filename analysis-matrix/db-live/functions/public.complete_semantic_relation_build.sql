-- live definition (pg_get_functiondef), overloads: 1

-- args: p_semantic_unit_id uuid
CREATE OR REPLACE FUNCTION public.complete_semantic_relation_build(p_semantic_unit_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  update canonical_semantic_units
  set
    relation_status = 'done',
    updated_at = now()
  where id = p_semantic_unit_id;
end;
$function$
