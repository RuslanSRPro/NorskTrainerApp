-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.claim_next_semantic_relation_build(p_limit integer DEFAULT 50)
 RETURNS TABLE(semantic_unit_id uuid, canonical_form text, normalized_form text, semantic_type text, pos text, confidence text)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  return query
  update canonical_semantic_units u
  set
    relation_status = 'processing',
    updated_at = now()
  where u.id in (
    select q.id
    from canonical_semantic_units q
    where q.trusted = true
      and q.relation_status in ('pending', 'retry')
    order by q.created_at
    limit p_limit
    for update skip locked
  )
  returning
    u.id,
    u.canonical_form,
    u.normalized_form,
    u.semantic_type,
    u.pos,
    u.confidence;
end;
$function$
