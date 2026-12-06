-- live definition (pg_get_functiondef), overloads: 1

-- args: p_actual jsonb, p_expected jsonb
CREATE OR REPLACE FUNCTION public.grammar_shadow_v2_jsonb_has_all(p_actual jsonb, p_expected jsonb)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  WITH actual AS (
    SELECT value #>> '{}' AS v
    FROM jsonb_array_elements(
      CASE
        WHEN jsonb_typeof(coalesce(p_actual,'[]'::jsonb))='array'
        THEN coalesce(p_actual,'[]'::jsonb)
        ELSE jsonb_build_array(p_actual)
      END
    )
  ),
  expected AS (
    SELECT value #>> '{}' AS v
    FROM jsonb_array_elements(
      CASE
        WHEN jsonb_typeof(coalesce(p_expected,'[]'::jsonb))='array'
        THEN coalesce(p_expected,'[]'::jsonb)
        ELSE jsonb_build_array(p_expected)
      END
    )
  )
  SELECT NOT EXISTS (
    SELECT 1
    FROM expected e
    WHERE NOT EXISTS (
      SELECT 1
      FROM actual a
      WHERE a.v=e.v
    )
  );
$function$
