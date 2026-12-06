-- live definition (pg_get_functiondef), overloads: 1

-- args: subtype text, allow_empty boolean
CREATE OR REPLACE FUNCTION private.lexeme360_subtype_is_displayable_v1(subtype text, allow_empty boolean DEFAULT true)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
  select case
    when nullif(btrim(subtype), '') is null then allow_empty
    else lower(btrim(subtype)) = any(array[
      'particle_variant',
      'expression_family',
      'idiom_extension',
      'grammar_pattern',
      'prepositional_verb',
      'reflexive_expression',
      'collocation_with_shift',
      'particle_verb',
      'reflexive_particle_verb',
      'reflexive_construction',
      'verb_expression',
      'idiom',
      'ordbokene_sub_article',
      'has_expression',
      'naob_expression'
    ])
  end;
$function$
