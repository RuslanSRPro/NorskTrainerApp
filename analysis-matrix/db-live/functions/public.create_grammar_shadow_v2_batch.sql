-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_corpus_version text
CREATE OR REPLACE FUNCTION public.create_grammar_shadow_v2_batch(p_release_code text DEFAULT 'runtime-structural-v1'::text, p_corpus_version text DEFAULT 'shadow-corpus-v2.0'::text)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_release_id uuid;
  v_release_status text;
  v_expected integer;
  v_id uuid;
BEGIN
  SELECT id,status
  INTO v_release_id,v_release_status
  FROM public.grammar_runtime_releases
  WHERE code=p_release_code;

  IF v_release_id IS NULL THEN
    RAISE EXCEPTION
      'Runtime release % not found',
      p_release_code;
  END IF;

  IF v_release_status NOT IN ('golden','shadow') THEN
    RAISE EXCEPTION
      'Shadow V2 requires golden/shadow release, got %',
      v_release_status;
  END IF;

  SELECT count(*)
  INTO v_expected
  FROM public.grammar_shadow_v2_corpus_cases
  WHERE corpus_version=p_corpus_version
    AND is_active;

  IF v_expected<30 THEN
    RAISE EXCEPTION
      'Shadow V2 corpus must contain at least 30 active cases; found %',
      v_expected;
  END IF;

  INSERT INTO public.grammar_shadow_v2_batches(
    runtime_release_id,
    corpus_version,
    active_legacy_rule_checksum,
    status,
    expected_cases,
    metadata,
    started_at
  )
  VALUES(
    v_release_id,
    p_corpus_version,
    public.grammar_shadow_v2_legacy_rule_checksum(),
    'running',
    v_expected,
    jsonb_build_object(
      'release_code',
        p_release_code,

      'comparison_contract',
        'grammar-shadow-comparison-v2.2',

      'expectation_contract',
        'grammar-shadow-expectations-v2.2',

      'evaluation_contract',
        'grammar-shadow-comparator-v2.2',

      'legacy_is_oracle',
        false,

      'legacy_response_profile',
        'model',

      'legacy_trace_level',
        'none'
    ),
    now()
  )
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$
