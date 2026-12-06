-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.run_adjective_degree_rule_first_shadow_v1(p_lexeme_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select grammar_pilot.execute_adjective_degree_rule_first_v1(p_lexeme_id);
$function$
