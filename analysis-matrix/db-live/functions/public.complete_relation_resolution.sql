-- live definition (pg_get_functiondef), overloads: 1

-- args: p_relation_id uuid, p_target_entity_type text, p_target_entity_id uuid, p_status text
CREATE OR REPLACE FUNCTION public.complete_relation_resolution(p_relation_id uuid, p_target_entity_type text, p_target_entity_id uuid, p_status text)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  update public.authoritative_semantic_relations
  set
    target_entity_type = p_target_entity_type,
    target_entity_id = p_target_entity_id,
    status = p_status,
    updated_at = now()
  where id = p_relation_id;
end;
$function$
