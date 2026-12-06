-- live definition (pg_get_functiondef), overloads: 1

-- args: p_type text, p_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_entity_lemma_v1(p_type text, p_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT CASE WHEN p_type = 'expression' THEN (SELECT x.lemma FROM public.expression_catalog x WHERE x.id = p_id)
              ELSE (SELECT l.lemma FROM public.lexemes l WHERE l.id = p_id) END;
$function$
