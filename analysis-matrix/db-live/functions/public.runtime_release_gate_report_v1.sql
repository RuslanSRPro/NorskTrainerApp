-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_target text, p_mode text
CREATE OR REPLACE FUNCTION public.runtime_release_gate_report_v1(p_release_code text, p_target text, p_mode text DEFAULT 'normal'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare rel record; g record; gr jsonb; gates jsonb := '[]'::jsonb; ok boolean := true; rpc jsonb; base jsonb;
begin
  select * into rel from public.grammar_runtime_releases where code = p_release_code;
  if not found then raise exception 'release_not_found: %', p_release_code; end if;
  for g in select gate_function from public.grammar_runtime_release_gates_v1
            where release_id = rel.id and p_target = any(required_for) order by gate_function loop
    if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'public' and p.proname = g.gate_function and p.pronargs >= 1
                      and p.proargtypes[0] = 'text'::regtype and p.prorettype = 'jsonb'::regtype) then
      ok := false;
      gates := gates || jsonb_build_array(jsonb_build_object('gate', g.gate_function, 'ok', false, 'error', 'gate_function_missing'));
      continue;
    end if;
    begin
      execute format('select public.%I($1)', g.gate_function) into gr using p_release_code;
      gates := gates || jsonb_build_array(jsonb_build_object('gate', g.gate_function,
                 'ok', coalesce((gr->>'ok')::boolean, false), 'passed', gr->'passed', 'total', gr->'total',
                 'detail', case when coalesce((gr->>'ok')::boolean, false) then null else left(gr::text, 600) end));
      if not coalesce((gr->>'ok')::boolean, false) then ok := false; end if;
    exception when others then
      ok := false;
      gates := gates || jsonb_build_array(jsonb_build_object('gate', g.gate_function, 'ok', false, 'error', left(sqlerrm, 300)));
    end;
  end loop;
  if p_mode <> 'baseline_bootstrap' and jsonb_array_length(gates) = 0 then
    ok := false;  -- a non-baseline release must declare at least one golden gate
    gates := gates || jsonb_build_array(jsonb_build_object('gate', 'declared_gates', 'ok', false, 'error', 'no_gates_registered'));
  end if;
  rpc := public.runtime_release_rpc_path_check_v1(p_release_code);
  ok := ok and coalesce((rpc->>'ok')::boolean, false);  -- baseline parity is diagnostic only (R144)
  return jsonb_build_object('ok', ok, 'release_code', p_release_code, 'target', p_target, 'mode', p_mode,
                            'release_gates', gates, 'rpc_path', rpc);  -- baseline parity: separate diagnostic, not a gate (R144)
end $function$
