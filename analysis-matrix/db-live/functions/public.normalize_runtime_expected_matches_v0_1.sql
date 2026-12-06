-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expected jsonb
CREATE OR REPLACE FUNCTION public.normalize_runtime_expected_matches_v0_1(p_expected jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT coalesce(
    jsonb_agg(
      (e - 'expected_actions' - 'expected_diagnostics')
      || jsonb_build_object(
           'actions',coalesce(e->'expected_actions','[]'::jsonb),
           'diagnostics',coalesce(e->'expected_diagnostics','[]'::jsonb)
         )
    ),
    '[]'::jsonb
  )
  FROM jsonb_array_elements(coalesce(p_expected,'[]'::jsonb)) e;
$function$
