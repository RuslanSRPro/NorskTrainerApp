-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v32_sentence(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.32'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_result jsonb;
begin
  v_result := public.apply_structural_dependency_bridge_v1(
    public.analyze_text_structural_shadow_core_v32_tokenized(p_text,p_release_code),
    p_release_code
  );

  return jsonb_set(
    v_result,
    '{engine_version}',
    to_jsonb('grammar-structural-shadow-v2'::text),
    true
  );
end;
$function$
