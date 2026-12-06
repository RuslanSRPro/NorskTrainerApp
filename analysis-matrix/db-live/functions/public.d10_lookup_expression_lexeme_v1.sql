-- live definition (pg_get_functiondef), overloads: 1

-- args: p_key text
CREATE OR REPLACE FUNCTION public.d10_lookup_expression_lexeme_v1(p_key text)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE ids uuid[]; v uuid;
BEGIN
 IF p_key IS NULL OR length(p_key)>500 THEN RETURN NULL; END IF;
 SELECT array_agg(DISTINCT private.d10_canonical_card_id_v1(e.lexeme_id)) INTO ids FROM public.expression_catalog e
  WHERE e.normalized_key=public.d10_expression_lemma_identity_v1(p_key) AND e.lexeme_id IS NOT NULL;
 IF cardinality(ids)<>1 THEN RETURN NULL; END IF;
 SELECT l.id INTO v FROM public.lexemes l WHERE l.id=ids[1] AND l.pos='expression'
  AND l.is_learning_lexeme AND coalesce(l.dictionary_status,'active')='active';
 RETURN v;
END $function$
