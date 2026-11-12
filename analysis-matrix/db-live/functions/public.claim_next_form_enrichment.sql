-- live definition (pg_get_functiondef), overloads: 2

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.claim_next_form_enrichment(p_limit integer DEFAULT 20)
 RETURNS SETOF lexeme_form_enrichment
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  return query
  update lexeme_form_enrichment f
  set
    status = 'processing',
    attempt_count = attempt_count + 1,
    updated_at = now()
  where f.id in (
    select id
    from lexeme_form_enrichment
    where status in ('pending', 'retry')
      and attempt_count < max_attempts
    order by created_at
    limit p_limit
    for update skip locked
  )
  returning f.*;
end;
$function$

-- args: p_limit integer, p_job_id uuid
CREATE OR REPLACE FUNCTION public.claim_next_form_enrichment(p_limit integer DEFAULT 20, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS SETOF lexeme_form_enrichment
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  return query
  update public.lexeme_form_enrichment f
  set
    status = 'processing',
    attempt_count = attempt_count + 1,
    updated_at = now()
  where f.id in (
    select q.id
    from public.lexeme_form_enrichment q
    where q.status in ('pending', 'retry')
      and q.attempt_count < q.max_attempts
      and (
        p_job_id is null
        or q.job_id = p_job_id
      )
    order by q.created_at
    limit p_limit
    for update skip locked
  )
  returning f.*;
end;
$function$
