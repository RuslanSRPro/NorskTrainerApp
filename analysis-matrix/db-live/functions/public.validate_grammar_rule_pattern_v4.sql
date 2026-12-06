-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pattern_type text, p_pattern jsonb
CREATE OR REPLACE FUNCTION public.validate_grammar_rule_pattern_v4(p_pattern_type text, p_pattern jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
begin

  if p_pattern_type = 'phrase_pattern' then
    return public.validate_canonical_phrase_pattern_v2(
      p_pattern
    );
  end if;

  -- Preserve all existing non-phrase validation semantics.
  return public.validate_grammar_rule_pattern_v3(
    p_pattern_type,
    p_pattern
  );

end;
$function$
