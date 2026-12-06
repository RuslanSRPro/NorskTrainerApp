-- live definition (pg_get_functiondef), overloads: 1

-- args: p_source text, p_query text, p_query_type text, p_status text, p_quality text, p_result_json jsonb, p_error_message text, p_ttl_hours integer, p_adapter_version text
CREATE OR REPLACE FUNCTION public.save_source_lookup_cache(p_source text, p_query text, p_query_type text, p_status text, p_quality text DEFAULT NULL::text, p_result_json jsonb DEFAULT '{}'::jsonb, p_error_message text DEFAULT NULL::text, p_ttl_hours integer DEFAULT 168, p_adapter_version text DEFAULT 'legacy'::text)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
declare
  v_id uuid;
begin
  insert into public.source_lookup_cache (
    source,
    query,
    query_type,
    normalized_query,
    adapter_version,
    status,
    quality,
    result_json,
    error_message,
    checked_at,
    expires_at
  )
  values (
    p_source,
    p_query,
    p_query_type,
    lower(trim(p_query)),
    p_adapter_version,
    p_status,
    p_quality,
    p_result_json,
    p_error_message,
    now(),
    now() + make_interval(hours => p_ttl_hours)
  )
  on conflict (
    source,
    query_type,
    normalized_query,
    adapter_version
  )
  do update set
    status = excluded.status,
    quality = excluded.quality,
    result_json = excluded.result_json,
    error_message = excluded.error_message,
    checked_at = now(),
    expires_at = excluded.expires_at,
    updated_at = now()
  returning id into v_id;

  return v_id;
end;
$function$
