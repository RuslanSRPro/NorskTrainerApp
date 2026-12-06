-- live definition (pg_get_functiondef), overloads: 1

-- args: p_actual jsonb, p_expected_rule_matches jsonb, p_expected_tokens jsonb, p_expected_dependencies jsonb, p_expected_diagnostics jsonb
CREATE OR REPLACE FUNCTION public.compare_runtime_golden_v0_1(p_actual jsonb, p_expected_rule_matches jsonb, p_expected_tokens jsonb, p_expected_dependencies jsonb, p_expected_diagnostics jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
DECLARE
  v_expected_matches jsonb;
  v_rule_matches_ok boolean;
  v_tokens_ok boolean;
  v_dependencies_ok boolean;
  v_diagnostics_ok boolean;
  v_passed boolean;
BEGIN
  v_expected_matches :=
    public.normalize_runtime_expected_matches_v0_1(
      p_expected_rule_matches
    );

  -- Rule matches/tokens/dependencies are partial assertions.
  -- Top-level diagnostics are exact: [] means absolutely no diagnostic.
  v_rule_matches_ok :=
    coalesce(p_actual->'rule_matches','[]'::jsonb)
      @> v_expected_matches;

  v_tokens_ok :=
    coalesce(p_actual->'tokens','[]'::jsonb)
      @> coalesce(p_expected_tokens,'[]'::jsonb);

  v_dependencies_ok :=
    coalesce(p_actual->'dependencies','[]'::jsonb)
      @> coalesce(p_expected_dependencies,'[]'::jsonb);

  v_diagnostics_ok :=
    coalesce(p_actual->'diagnostics','[]'::jsonb)
      = coalesce(p_expected_diagnostics,'[]'::jsonb);

  v_passed :=
    v_rule_matches_ok
    AND v_tokens_ok
    AND v_dependencies_ok
    AND v_diagnostics_ok;

  RETURN jsonb_build_object(
    'passed',v_passed,
    'checks',jsonb_build_object(
      'rule_matches',v_rule_matches_ok,
      'tokens',v_tokens_ok,
      'dependencies',v_dependencies_ok,
      'diagnostics',v_diagnostics_ok
    ),
    'expected',jsonb_build_object(
      'rule_matches',v_expected_matches,
      'tokens',coalesce(p_expected_tokens,'[]'::jsonb),
      'dependencies',coalesce(p_expected_dependencies,'[]'::jsonb),
      'diagnostics',coalesce(p_expected_diagnostics,'[]'::jsonb)
    ),
    'actual',p_actual
  );
END;
$function$
