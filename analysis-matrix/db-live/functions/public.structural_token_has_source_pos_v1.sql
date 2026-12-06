-- live definition (pg_get_functiondef), overloads: 1

-- args: p_token jsonb, p_pos text
CREATE OR REPLACE FUNCTION public.structural_token_has_source_pos_v1(p_token jsonb, p_pos text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM jsonb_array_elements(
      coalesce(
        p_token#>'{surface_resolution,candidates}',
        '[]'::jsonb
      )
    ) x
    WHERE x->>'source_pos'=p_pos
  );
$function$
