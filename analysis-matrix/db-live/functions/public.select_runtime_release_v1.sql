-- live definition (pg_get_functiondef), overloads: 1

-- args: p_user_id uuid
CREATE OR REPLACE FUNCTION public.select_runtime_release_v1(p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare c text;
begin
  if p_user_id is not null then
    select r.code into c
      from public.grammar_runtime_release_canary_users_v1 u
      join public.grammar_runtime_releases r on r.id = u.release_id
     where u.user_id = p_user_id and r.status = 'canary'
     order by u.added_at desc limit 1;
    if c is not null then return jsonb_build_object('release_code', c, 'origin', 'canary'); end if;
  end if;
  select code into c from public.grammar_runtime_releases where status = 'active';
  if c is not null then return jsonb_build_object('release_code', c, 'origin', 'active'); end if;
  return jsonb_build_object('release_code', 'runtime-structural-v1.37', 'origin', 'fallback_no_active_release');
end $function$
