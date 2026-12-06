-- live definition (pg_get_functiondef), overloads: 1

-- args: p_actions jsonb
CREATE OR REPLACE FUNCTION public.execute_scalar_rule_actions_v1(p_actions jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
 v_action jsonb; v_name text; v_score int:=0; v_protected boolean:=false;
 v_interpretations jsonb:='[]'::jsonb; v_traces jsonb:='[]'::jsonb; v_diagnostics jsonb:='[]'::jsonb;
 v_structural jsonb:='[]'::jsonb; v_unsupported jsonb:='[]'::jsonb; v_events jsonb:='[]'::jsonb;
begin
 for v_action in select value from jsonb_array_elements(coalesce(p_actions,'[]'::jsonb)) loop
  v_name:=v_action->>'action';
  case v_name
   when 'add_candidate_score' then v_score:=v_score+coalesce((v_action->>'delta')::int,0);
   when 'subtract_candidate_score' then v_score:=v_score-coalesce((v_action->>'delta')::int,0);
   when 'protect_candidate' then v_protected:=true;
   when 'add_interpretation' then v_interpretations:=v_interpretations||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('value',v_action->'value','target',v_action->>'target','reason_code',v_action->>'reason_code')));
   when 'add_trace' then v_traces:=v_traces||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('value',v_action->'value','target',v_action->>'target','reason_code',v_action->>'reason_code')));
   when 'emit_diagnostic' then v_diagnostics:=v_diagnostics||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('value',v_action->'value','target',v_action->>'target','severity',v_action->>'severity','reason_code',v_action->>'reason_code')));
   when 'create_phrase','set_head','create_dependency','create_clause','set_role' then v_structural:=v_structural||jsonb_build_array(v_action);
   else v_unsupported:=v_unsupported||jsonb_build_array(jsonb_build_object('action',v_name,'input',v_action));
  end case;
  v_events:=v_events||jsonb_build_array(jsonb_build_object('action',v_name,'supported',v_name in ('add_candidate_score','subtract_candidate_score','protect_candidate','add_interpretation','add_trace','emit_diagnostic','create_phrase','set_head','create_dependency','create_clause','set_role')));
 end loop;
 return jsonb_build_object('version','scalar-rule-actions-v1','score_delta',v_score,'protected',v_protected,'interpretations',v_interpretations,'traces',v_traces,'diagnostics',v_diagnostics,'structural_actions',v_structural,'unsupported_actions',v_unsupported,'events',v_events,'fully_supported',jsonb_array_length(v_unsupported)=0);
end;
$function$
