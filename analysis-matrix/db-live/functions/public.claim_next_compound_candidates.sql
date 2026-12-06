-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.claim_next_compound_candidates(p_limit integer DEFAULT 20)
 RETURNS TABLE(id uuid, source_entity_type text, source_entity_id uuid, target_text text, source text, confidence text, evidence jsonb, urls jsonb)
 LANGUAGE plpgsql
AS $function$
begin
  return query
  select
    r.id,
    r.source_entity_type,
    r.source_entity_id,
    r.target_text,
    r.source,
    r.confidence,
    r.evidence,
    r.urls
  from public.authoritative_semantic_relations r
  where
    r.status = 'candidate'
    and r.relation_type = 'compound_component_candidate'
  order by r.created_at asc
  limit p_limit
  for update skip locked;
end;
$function$
