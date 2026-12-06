-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer, p_job_id uuid
CREATE OR REPLACE FUNCTION public.claim_next_expression_semantic_audit(p_limit integer DEFAULT 20, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, expression_id uuid, lemma text, display_form text, normalized_key text, pos text, expression_subtype text, translation_ua text, translation_en text, cefr text, frequency_rank integer, frequency_level text, topic text, verification_tier text, source_verified text, verification_status text, verification_evidence jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  return query
  update public.expression_semantic_enrichment ese
  set
    status = 'processing',
    updated_at = now()
  from public.expression_catalog ec
  where ese.expression_id = ec.id
    and ese.id in (
      select q.id
      from public.expression_semantic_enrichment q
      where q.status in ('pending', 'retry')
        and (
          p_job_id is null
          or exists (
            select 1
            from public.lexeme_processing_items i
            where i.job_id = p_job_id
              and i.expression_id = q.expression_id
          )
        )
      order by q.created_at
      limit p_limit
      for update skip locked
    )
  returning
    ese.id,
    ese.expression_id,
    ec.lemma,
    ec.display_form,
    ec.normalized_key,
    ec.pos,
    ec.expression_subtype,
    ec.translation_ua,
    ec.translation_en,
    ec.cefr,
    ec.frequency_rank,
    ec.frequency_level,
    ec.topic,
    ec.verification_tier,
    ec.source_verified,
    ec.verification_status,
    ec.verification_evidence;
end;
$function$
