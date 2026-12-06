-- live definition (pg_get_functiondef), overloads: 1

-- args: p_source text, p_query text, p_query_type text, p_adapter_version text
CREATE OR REPLACE FUNCTION public.get_cached_source_lookup(p_source text, p_query text, p_query_type text DEFAULT 'lemma'::text, p_adapter_version text DEFAULT 'legacy'::text)
 RETURNS TABLE(id uuid, status text, quality text, result_json jsonb, checked_at timestamp with time zone, expires_at timestamp with time zone, is_expired boolean)
 LANGUAGE sql
 STABLE
AS $function$
  select
    c.id,
    c.status,
    c.quality,
    c.result_json,
    c.checked_at,
    c.expires_at,
    false as is_expired
  from public.source_lookup_cache c
  where
    c.source = p_source
    and c.query_type = p_query_type
    and c.normalized_query = lower(trim(p_query))
    and c.adapter_version = p_adapter_version
    and (
      c.expires_at is null
      or c.expires_at >= now()
    )
  order by c.checked_at desc
  limit 1;
$function$
