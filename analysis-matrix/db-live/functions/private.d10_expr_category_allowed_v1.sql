-- live definition (pg_get_functiondef), overloads: 1

-- args: p text
CREATE OR REPLACE FUNCTION private.d10_expr_category_allowed_v1(p text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT p = ANY (ARRAY['idiom', 'fixed_expression', 'collocation', 'particle_verb', 'prepositional_verb',
    'lexical_reflexive', 'reflexive_particle_verb', 'time_expression', 'conversation_phrase', 'discourse_marker',
    'proverb'])
$function$
