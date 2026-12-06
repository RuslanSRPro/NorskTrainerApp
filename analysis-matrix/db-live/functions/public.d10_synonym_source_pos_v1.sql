-- live definition (pg_get_functiondef), overloads: 1

-- args: p_entity_type text, p_entity_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_source_pos_v1(p_entity_type text, p_entity_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT CASE
    WHEN p_entity_type = 'lexeme' THEN (SELECT nullif(l.pos, '') FROM public.lexemes l WHERE l.id = p_entity_id)
    ELSE (SELECT public.d10_expression_semantic_pos_v1(coalesce(x.lemma, x.normalized_key))
          FROM public.expression_catalog x WHERE x.id = p_entity_id)
  END;
$function$
