-- live definition (pg_get_functiondef), overloads: 1

-- args: p_token_index integer, p_surface text, p_normalized text, p_prev_token text, p_next_token text, p_release_id uuid
CREATE OR REPLACE FUNCTION public.build_shadow_token_lexical_v1(p_token_index integer, p_surface text, p_normalized text, p_prev_token text, p_next_token text, p_release_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_release_code text;
  v_base jsonb;
  v_classes jsonb;
BEGIN
  SELECT code
  INTO v_release_code
  FROM public.grammar_runtime_releases
  WHERE id=p_release_id;

  IF v_release_code IS NULL THEN
    RAISE EXCEPTION
      'Runtime release id % not found',
      p_release_id;
  END IF;

  v_base :=
    public.build_shadow_token_v1(
      p_token_index,
      p_surface,
      p_normalized,
      p_prev_token,
      p_next_token,
      p_release_id
    );

  v_classes :=
    public.resolve_token_grammar_lexical_classes_v1(
      p_normalized,
      coalesce(
        v_base#>'{surface_resolution,candidates}',
        '[]'::jsonb
      ),
      v_release_code
    );

  RETURN
    v_base
    || jsonb_build_object(
         'lexical_classes',v_classes,
         'lexical_class_resolution',
           jsonb_build_object(
             'resolver_version','lexical-class-resolver-v1',
             'class_count',jsonb_array_length(v_classes),
             'release_code',v_release_code
           )
       );
END;
$function$
