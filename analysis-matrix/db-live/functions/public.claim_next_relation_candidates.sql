-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.claim_next_relation_candidates(p_limit integer DEFAULT 20)
 RETURNS TABLE(id uuid, source_entity_type text, source_entity_id uuid, relation_type text, target_text text)
 LANGUAGE plpgsql
AS $function$
begin
  return query
  select
    r.id,
    r.source_entity_type,
    r.source_entity_id,
    r.relation_type,
    r.target_text
  from public.authoritative_semantic_relations r
  where
    r.status = 'candidate'
    and r.target_entity_id is null
  order by r.created_at asc
  limit p_limit
  for update skip locked;
end;
$function$
