-- live definition (pg_get_functiondef), overloads: 1

-- args: p_readings jsonb, p_evidence jsonb
CREATE OR REPLACE FUNCTION public.resolve_morph_readings_v1(p_readings jsonb, p_evidence jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v_reading jsonb; v_ev jsonb; v_ok boolean; v_key text; v_reason text;
  v_survivors jsonb:='[]'::jsonb; v_rejected jsonb:='[]'::jsonb;
  v_original_count integer:=jsonb_array_length(coalesce(p_readings,'[]'::jsonb));
  v_survivor_count integer; v_unsupported integer:=0; v_selected jsonb; v_status text;
begin
  select count(*)::int into v_unsupported
  from jsonb_array_elements(coalesce(p_evidence,'[]'::jsonb)) e
  where coalesce(e->>'type','') not in ('feature_constraint','reading_key');

  if v_unsupported>0 then
    return jsonb_build_object('resolver_version','morphological-disambiguation-v1','status','unsupported','reading_count',v_original_count,'selected_reading_id',null,'selected_reading_key',null,'selected_reading',null,'surviving_readings',coalesce(p_readings,'[]'::jsonb),'rejected_readings','[]'::jsonb,'evidence',coalesce(p_evidence,'[]'::jsonb),'confidence',null);
  end if;

  for v_reading in select r from jsonb_array_elements(coalesce(p_readings,'[]'::jsonb)) r loop
    v_key:=coalesce(v_reading->>'candidate_id','')||'|'||coalesce(v_reading->>'reading_id','');
    v_ok:=true; v_reason:=null;
    for v_ev in select e from jsonb_array_elements(coalesce(p_evidence,'[]'::jsonb)) e loop
      if v_ev->>'type'='feature_constraint' then
        if not public.morph_features_compatible_v1(v_reading->'features',coalesce(v_ev->'features','{}'::jsonb)) then
          v_ok:=false; v_reason:=coalesce(v_ev->>'reason_code','feature_constraint_conflict'); exit;
        end if;
      elsif v_ev->>'type'='reading_key' then
        if v_key<>v_ev->>'reading_key' then
          v_ok:=false; v_reason:=coalesce(v_ev->>'reason_code','reading_key_constraint'); exit;
        end if;
      end if;
    end loop;
    if v_ok then
      v_survivors:=v_survivors||jsonb_build_array(v_reading||jsonb_build_object('reading_key',v_key));
    else
      v_rejected:=v_rejected||jsonb_build_array(v_reading||jsonb_build_object('reading_key',v_key,'rejected_by',v_reason));
    end if;
  end loop;

  v_survivor_count:=jsonb_array_length(v_survivors);
  if v_original_count=0 then v_status:='no_morph_reading';
  elsif v_survivor_count=0 then v_status:='conflict';
  elsif v_survivor_count=1 then
    v_selected:=v_survivors->0;
    if v_original_count=1 and jsonb_array_length(coalesce(p_evidence,'[]'::jsonb))=0 then v_status:='resolved_single'; else v_status:='resolved_by_evidence'; end if;
  else v_status:='ambiguous';
  end if;

  return jsonb_build_object(
    'resolver_version','morphological-disambiguation-v1',
    'status',v_status,
    'reading_count',v_original_count,
    'surviving_count',v_survivor_count,
    'selected_reading_id',v_selected->>'reading_id',
    'selected_reading_key',v_selected->>'reading_key',
    'selected_candidate_id',v_selected->>'candidate_id',
    'selected_lemma',v_selected->>'lemma',
    'selected_source_pos',v_selected->>'source_pos',
    'selected_reading',v_selected,
    'surviving_readings',v_survivors,
    'rejected_readings',v_rejected,
    'evidence',coalesce(p_evidence,'[]'::jsonb),
    'confidence',case when v_status in ('resolved_single','resolved_by_evidence') then 'high' else null end
  );
end;
$function$
