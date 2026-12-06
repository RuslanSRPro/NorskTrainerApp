-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.run_text_shadow_runtime_v1(p_text text, p_release_code text DEFAULT 'runtime-proof-v0'::text)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_result jsonb;
  v_release_id uuid;
  v_id uuid;
BEGIN
  v_result :=
    public.analyze_text_shadow_runtime_v1(
      p_text,
      p_release_code
    );

  v_release_id :=
    (v_result#>>'{runtime_release,id}')::uuid;

  INSERT INTO public.grammar_shadow_analysis_runs(
    runtime_release_id,
    input_text,
    status,
    result_json,
    warnings,
    engine_version,
    tokenizer_version,
    resolver_version
  )
  VALUES(
    v_release_id,
    p_text,
    v_result->>'status',
    v_result,
    coalesce(v_result->'warnings','[]'::jsonb),
    'grammar-shadow-runtime-v1',
    'legacy-simple-v1',
    'surface-resolver-v2.0'
  )
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$
