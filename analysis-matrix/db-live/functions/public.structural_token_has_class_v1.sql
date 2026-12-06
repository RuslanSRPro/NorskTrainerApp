-- live definition (pg_get_functiondef), overloads: 1

-- args: p_token jsonb, p_class_code text
CREATE OR REPLACE FUNCTION public.structural_token_has_class_v1(p_token jsonb, p_class_code text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM jsonb_array_elements(
      coalesce(
        p_token->'lexical_classes',
        '[]'::jsonb
      )
    ) x
    WHERE x->>'class_code'=p_class_code
  );
$function$
