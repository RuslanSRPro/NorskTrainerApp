-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer, p_job_id uuid
CREATE OR REPLACE FUNCTION public.claim_next_semantic_normalization(p_limit integer DEFAULT 50, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(enrichment_id uuid, lexeme_id uuid, lemma text, pos text, review_status text, semantic_confidence text)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  return query
  update public.lexeme_semantic_enrichment se
  set
    normalization_status = 'processing',
    updated_at = now()
  from public.lexemes l
  where se.lexeme_id = l.id
    and se.review_status = 'trusted'
    and coalesce(se.normalization_status, 'pending') in ('pending', 'retry')
    and se.id in (
      select q.id
      from public.lexeme_semantic_enrichment q
      where q.review_status = 'trusted'
        and coalesce(q.normalization_status, 'pending') in ('pending', 'retry')
        and (
          p_job_id is null
          or exists (
            select 1
            from public.lexeme_processing_items i
            where i.job_id = p_job_id
              and i.lexeme_id = q.lexeme_id
          )
        )
      order by q.created_at
      limit p_limit
      for update skip locked
    )
  returning
    se.id,
    se.lexeme_id,
    l.lemma,
    l.pos,
    se.review_status,
    se.semantic_confidence;
end;
$function$
