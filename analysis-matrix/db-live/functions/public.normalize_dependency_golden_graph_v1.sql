-- live definition (pg_get_functiondef), overloads: 1

-- args: p_graph jsonb
CREATE OR REPLACE FUNCTION public.normalize_dependency_golden_graph_v1(p_graph jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_result jsonb := coalesce(p_graph, '{}'::jsonb);
  v_arr jsonb;
begin
  if jsonb_typeof(v_result->'clauses')='array' then
    select coalesce(jsonb_agg(
      e.value
      || case when e.value ? 'finite_surface'
           then jsonb_build_object('finite_surface', public.normalize_surface_form(e.value->>'finite_surface'))
           else '{}'::jsonb end
      || case when e.value ? 'subject_surface'
           then jsonb_build_object('subject_surface', public.normalize_surface_form(e.value->>'subject_surface'))
           else '{}'::jsonb end
      order by e.ord
    ), '[]'::jsonb)
    into v_arr
    from jsonb_array_elements(v_result->'clauses') with ordinality e(value,ord);
    v_result := jsonb_set(v_result,'{clauses}',v_arr,false);
  end if;

  if jsonb_typeof(v_result->'phrases')='array' then
    select coalesce(jsonb_agg(
      e.value
      || case when e.value ? 'head_surface'
           then jsonb_build_object('head_surface', public.normalize_surface_form(e.value->>'head_surface'))
           else '{}'::jsonb end
      order by e.ord
    ), '[]'::jsonb)
    into v_arr
    from jsonb_array_elements(v_result->'phrases') with ordinality e(value,ord);
    v_result := jsonb_set(v_result,'{phrases}',v_arr,false);
  end if;

  if jsonb_typeof(v_result->'dependencies')='array' then
    select coalesce(jsonb_agg(
      e.value
      || case when e.value ? 'source_surface'
           then jsonb_build_object('source_surface', public.normalize_surface_form(e.value->>'source_surface'))
           else '{}'::jsonb end
      || case when e.value ? 'target_surface'
           then jsonb_build_object('target_surface', public.normalize_surface_form(e.value->>'target_surface'))
           else '{}'::jsonb end
      order by e.ord
    ), '[]'::jsonb)
    into v_arr
    from jsonb_array_elements(v_result->'dependencies') with ordinality e(value,ord);
    v_result := jsonb_set(v_result,'{dependencies}',v_arr,false);
  end if;

  if jsonb_typeof(v_result->'morph_resolutions')='array' then
    select coalesce(jsonb_agg(
      e.value
      || case when e.value ? 'surface'
           then jsonb_build_object('surface', public.normalize_surface_form(e.value->>'surface'))
           else '{}'::jsonb end
      order by e.ord
    ), '[]'::jsonb)
    into v_arr
    from jsonb_array_elements(v_result->'morph_resolutions') with ordinality e(value,ord);
    v_result := jsonb_set(v_result,'{morph_resolutions}',v_arr,false);
  end if;

  return v_result;
end;
$function$
