-- live definition (pg_get_functiondef), overloads: 1

-- args: p_key text
CREATE OR REPLACE FUNCTION private.d10_catalog_resolve_key_v1(p_key text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE found text[];
BEGIN
  IF p_key IS NULL OR btrim(p_key) = '' THEN RETURN p_key; END IF;
  IF EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.normalized_key = p_key) THEN RETURN p_key; END IF;
  SELECT array_agg(e.normalized_key) INTO found
  FROM public.expression_catalog e
  JOIN public.lexemes l ON l.id = e.lexeme_id
  WHERE lower(btrim(e.normalized_key)) = ANY (private.d10_article_twin_keys_v1(p_key))
    AND l.pos = 'expression' AND coalesce(l.dictionary_status, 'active') = 'active';
  IF found IS NOT NULL AND cardinality(found) = 1 THEN RETURN found[1]; END IF;
  RETURN p_key;
END $function$
