-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v1(p_text text, p_release_code text DEFAULT 'runtime-structural-v1'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_core jsonb;
BEGIN
  v_core :=
    public.analyze_text_structural_shadow_core_v1(
      p_text,
      p_release_code
    );

  RETURN
    public.apply_structural_dependency_bridge_v1(
      v_core,
      p_release_code
    );
END;
$function$
