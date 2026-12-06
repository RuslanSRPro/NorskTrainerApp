-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_target text, p_mode text, p_reason text
CREATE OR REPLACE FUNCTION public.promote_runtime_release_v1(p_release_code text, p_target text, p_mode text DEFAULT 'normal'::text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare rel record; prev record; rep jsonb; prev_code text;
begin
  select * into rel from public.grammar_runtime_releases where code = p_release_code for update;
  if not found then raise exception 'release_not_found: %', p_release_code; end if;
  if p_mode not in ('normal', 'baseline_bootstrap') then raise exception 'mode_invalid: %', p_mode; end if;
  if not (
       (p_mode = 'normal' and rel.status = 'shadow' and p_target = 'canary')
    or (p_mode = 'normal' and rel.status = 'canary' and p_target = 'active')
    or (p_mode = 'baseline_bootstrap' and rel.status = 'shadow' and p_target = 'active'
        and not exists (select 1 from public.grammar_runtime_releases where status in ('active', 'canary')))
  ) then
    raise exception 'transition_not_allowed: % % -> % (mode %)', p_release_code, rel.status, p_target, p_mode;
  end if;
  rep := public.runtime_release_gate_report_v1(p_release_code, p_target, p_mode);
  if not coalesce((rep->>'ok')::boolean, false) then
    raise exception 'gate_failed: %', left(rep::text, 1500);
  end if;
  if p_target = 'active' then
    select * into prev from public.grammar_runtime_releases where status = 'active' and id <> rel.id for update;
    if found then
      prev_code := prev.code;
      update public.grammar_runtime_releases
         set status = 'shadow',
             metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object('displaced_by_release', p_release_code,
                                                                              'displaced_at', now())
       where id = prev.id;
      insert into public.grammar_runtime_release_transitions_v1(release_id, from_status, to_status, mode, gates, reason)
      values (prev.id, 'active', 'shadow', p_mode, '{}'::jsonb, 'displaced by ' || p_release_code);
    end if;
    update public.grammar_runtime_releases
       set status = 'active', activated_at = now(),
           golden_passed_at = coalesce(golden_passed_at, now()),
           metadata = (coalesce(metadata, '{}'::jsonb) - 'displaced_by_release' - 'displaced_at')
                      || jsonb_build_object('previous_active_code', prev_code)
     where id = rel.id;
  else
    update public.grammar_runtime_releases
       set status = p_target, golden_passed_at = coalesce(golden_passed_at, now())
     where id = rel.id;
  end if;
  insert into public.grammar_runtime_release_transitions_v1(release_id, from_status, to_status, mode, gates, reason)
  values (rel.id, rel.status, p_target, p_mode, rep, p_reason);
  return jsonb_build_object('ok', true, 'release_code', p_release_code, 'from', rel.status, 'to', p_target,
                            'previous_active', prev_code, 'gates_ok', true);
end $function$
