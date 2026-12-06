-- live definition (pg_get_functiondef), overloads: 1

-- args: p_value jsonb
CREATE OR REPLACE FUNCTION public.grammar_shadow_v2_jsonb_text_array(p_value jsonb)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE
    WHEN p_value IS NULL OR p_value='null'::jsonb
      THEN ARRAY[]::text[]

    WHEN jsonb_typeof(p_value)='array'
      THEN coalesce(
        ARRAY(
          SELECT x.value #>> '{}'
          FROM jsonb_array_elements(p_value) x
          ORDER BY x.value #>> '{}'
        ),
        ARRAY[]::text[]
      )

    ELSE ARRAY[p_value #>> '{}']::text[]
  END;
$function$
