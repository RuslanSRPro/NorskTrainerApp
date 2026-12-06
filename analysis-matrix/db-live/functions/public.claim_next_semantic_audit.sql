-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer, p_job_id uuid
CREATE OR REPLACE FUNCTION public.claim_next_semantic_audit(p_limit integer DEFAULT 20, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, lexeme_id uuid, lemma text, pos text, translation_ua text, translation_en text, cefr text, frequency_rank integer, frequency_level text, topic text, verification_tier text, source_verified text, verification_status text, verification_evidence jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  return query
  update public.lexeme_semantic_enrichment se
  set
    status = 'processing',
    updated_at = now()
  from public.lexemes l
  where se.lexeme_id = l.id
    and se.id in (
      select q.id
      from public.lexeme_semantic_enrichment q
      where q.status in ('pending', 'retry')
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
    l.translation_ua,
    l.translation_en,
    l.cefr::text,
    l.frequency_rank,
    l.frequency_level,
    l.topic,
    l.verification_tier,
    l.source_verified,
    l.verification_status,
    l.verification_evidence;
end;
$function$
