-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_reason text
CREATE OR REPLACE FUNCTION public.demote_runtime_release_v1(p_release_code text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare rel record; prev_code text; restored text;
begin
  select * into rel from public.grammar_runtime_releases where code = p_release_code for update;
  if not found then raise exception 'release_not_found: %', p_release_code; end if;
  if rel.status = 'canary' then
    update public.grammar_runtime_releases set status = 'shadow' where id = rel.id;
  elsif rel.status = 'active' then
    prev_code := rel.metadata->>'previous_active_code';
    update public.grammar_runtime_releases set status = 'shadow' where id = rel.id;
    if prev_code is not null then
      update public.grammar_runtime_releases
         set status = 'active', metadata = metadata - 'displaced_by_release' - 'displaced_at'
       where code = prev_code and status = 'shadow' and metadata->>'displaced_by_release' = p_release_code
      returning code into restored;
      if restored is not null then
        insert into public.grammar_runtime_release_transitions_v1(release_id, from_status, to_status, mode, reason)
        select id, 'shadow', 'active', 'rollback', 'restored after demote of ' || p_release_code
          from public.grammar_runtime_releases where code = restored;
      end if;
    end if;
  else
    raise exception 'demote_not_allowed: % is %', p_release_code, rel.status;
  end if;
  insert into public.grammar_runtime_release_transitions_v1(release_id, from_status, to_status, mode, reason)
  values (rel.id, rel.status, 'shadow', 'rollback', p_reason);
  return jsonb_build_object('ok', true, 'release_code', p_release_code, 'from', rel.status, 'to', 'shadow',
                            'restored_active', restored);
end $function$
