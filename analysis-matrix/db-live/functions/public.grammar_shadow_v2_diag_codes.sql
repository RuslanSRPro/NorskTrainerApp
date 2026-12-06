-- live definition (pg_get_functiondef), overloads: 1

-- args: p_diagnostics jsonb
CREATE OR REPLACE FUNCTION public.grammar_shadow_v2_diag_codes(p_diagnostics jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT coalesce(
    jsonb_agg(code ORDER BY code),
    '[]'::jsonb
  )
  FROM (
    SELECT DISTINCT
      nullif(d->>'code','') AS code
    FROM jsonb_array_elements(
      CASE
        WHEN jsonb_typeof(coalesce(p_diagnostics,'[]'::jsonb))='array'
        THEN coalesce(p_diagnostics,'[]'::jsonb)
        ELSE '[]'::jsonb
      END
    ) d
    WHERE nullif(d->>'code','') IS NOT NULL
  ) q;
$function$
